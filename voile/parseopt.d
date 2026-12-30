/*******************************************************************************
 * コマンドライン引数のパーサー
 * 
 * getoptと同じくコマンドラインの解析を行う。
 * getoptとの違いは、getoptは関数の引数に基づいて引数の解析を行うが、
 * 本モジュールの parseOptions は、構造体の変数を引数に取ることで、構造体メンバ
 * に関連付けられたUDAによりコマンドライン引数の解析を行う。
 * 
 * また、コマンドラインの文字列と引数の配列を相互に変換できる。
 * 
 * - parseCommandLineArguments など : cmd、PowerShell、sh、bash などの規則で、文字列を引数の配列に分割する。
 * - buildCommandLineString など : 引数の配列から、各規則の引用符とエスケープを付けた文字列を組み立てる。
 * 
 *------------------------------------------------------------------------------
 *@help("Help messages for heading of application.\n")
 *struct Dat
 *{
 *  @help("Description of `value`")
 *  string value;
 *  
 *  string nonHelpedValue;
 *  
 *  @ignore
 *  string ignoredValue;
 *  
 *  @opt("a|aaaa") @help("Description of `i32value`")
 *  int i32value;
 *  
 *  @opt("f|ff")
 *  int f32value;
 *}
 *------------------------------------------------------------------------------
 * 
 * 構造体(型)に付与できるUDAは以下の通り
 * 
 * - help(str) : アプリケーションのヘルプメッセージ
 * - caseSensitive : コマンドライン引数の大文字小文字を区別するかどうか。デフォルトは区別しない。
 * - passThrough : 解釈されなかったコマンドライン引数を無視するか例外としてはじくか。デフォルトは例外としてはじく。
 * - binding : 短いコマンドライン引数を、まとめて指定できるか(`-abc`で`-a -b -c`と同じ解釈にさせるかどうか)
 * - assignChar(str) : コマンドライン引数の「割り当て」に使用する文字を指定できる。(デフォルトは`=`。`-a=xxx` や `--arg=xxx` など。区切り文字を変更可能。)
 * - arraySeparator(str) : コマンドライン引数の配列の区切り文字を指定できる。(デフォルトは`,`(カンマ)。`-a=xxx,yyy,zzz`の`,`を変更可能。)
 * - endOfOptions(str) : コマンドライン引数として解釈させる最後の文字を指定できる。(デフォルトは`--`で、`-a=xxx -b=yyy -- -c=zzz`では、`-a`と`-b`だけ解釈させる区切り文字として作用する。この区切り文字を変更可能。)
 * - shortOpt(str) : 短いコマンドライン引数として解釈させるprefixを指定できる。(デフォルトは`-`。`-a`などのように使われる。)
 * - longOpt(str) : 短いコマンドライン引数として解釈させるprefixを指定できる。(デフォルトは`--`。`--arg`などのように使われる。)
 * 
 * 構造体メンバーに付与できるUDAは以下の通り
 * 
 * - help(str) : 引数のヘルプメッセージ
 * - opt(str) : 引数。`"a|args"` とすることで、`-a`と`--args`を同時に定義可能。指定しなければオプションとして指定できない。
 * - required : 引数を指定することを必須化する。デフォルトは`false`。
 * - convBy!fn : 指定した関数`fn`によって引数の値をメンバ変数の型に変換する。
 * - ignore : 指定したメンバーをコマンドライン引数の解釈に使用しない。
 * 
 * コマンドライン引数の解釈の対象となるメンバーの型は以下の通り。※リストの上のものほど優先度が高い。
 * 
 * - convByが指定されている引数
 *   - T function(string arg)
 *   - void function(ref T dst, string arg)
 *   - void function(out T dst, string arg)
 *   - void function(in S dat, ref T dst, string arg)
 *   - void function(in S dat, out T dst, string arg)
 *   - void function(ref S dat, string arg)
 * - bool : 真偽値
 * - string : 文字列型
 * - T[] : 配列。std.conv.toにより、文字列がTに変換可能。
 * - V[K] : 連想配列。std.conv.toにより文字列がV, Kに変換可能。
 * - T : std.conv.toにより、文字列がTに変換可能。
 * - void function(bool shortPrefix, string arg)
 * - void function(string prefix, string arg)
 * - void function(string arg)
 * - void function(bool enabled)
 * - void function()
 */
module voile.parseopt;

import std.traits, std.meta;

private:
struct Help
{
	string help;
}


struct CaseSensitive
{
}
struct PassThrough
{
}
struct Binding
{
}
struct AssignChar
{
	dchar assignChar;
}
struct ArraySeparator
{
	dchar arraySeparator;
}

struct EndOfOptions
{
	string endOfOptions;
}

struct OptShort
{
	string[] optShort;
}
struct OptLong
{
	string[] optLong;
}

struct OptPrefix
{
	enum Type { none, shortOpt, longOpt }
	Type   type;
	string prefix;
}

OptPrefix[] sortPrefix(string[] shortOpt, string[] longOpt) pure @safe
{
	import std.algorithm, std.array, std.range;
	auto chained = chain(
		longOpt.map!(a => OptPrefix(OptPrefix.Type.longOpt, a)),
		shortOpt.map!(a => OptPrefix(OptPrefix.Type.shortOpt, a))).array;
	chained.sort!((a, b)=> a.prefix.length > b.prefix.length, SwapStrategy.stable);
	return chained;
}

@safe unittest
{
	alias sp = OptPrefix.Type.shortOpt;
	alias lp = OptPrefix.Type.longOpt;
	static assert(sortPrefix(["-"], ["--"])
		== [OptPrefix(lp, "--"), OptPrefix(sp, "-")]);
}



struct TypeOption
{
	string   help;
	bool     caseSensitive;
	bool     passThrough;
	bool     binding;
	dchar    assignChar;
	dchar    arraySeparator;
	string   endOfOptions;
	string[] optShort;
	string[] optLong;
}


template getUDA(alias T, OptType, string memberName)
{
	alias ValType = typeof(__traits(getMember, OptType, memberName));
	template get(UDAType, ValType defaultVal, string udaMemberName = memberName)
	{
		static if (hasUDA!(T, OptType))
		{
			enum get = __traits(getMember, getUDAs!(T, OptType)[0], memberName);
		}
		else static if (hasUDA!(T, UDAType))
		{
			static if (is(ValType == bool) && !__traits(hasMember, UDAType, memberName))
			{
				enum get = true;
			}
			else
			{
				enum get = __traits(getMember, getUDAs!(T, UDAType)[0], memberName);
			}
		}
		else
		{
			enum get = defaultVal;
		}
	}
}
template TypeOptionOf(T)
{
	enum TypeOptionOf = TypeOption(
		getUDA!(T, TypeOption, "help").get!(           Help,           null),
		getUDA!(T, TypeOption, "caseSensitive").get!(  CaseSensitive,  false),
		getUDA!(T, TypeOption, "passThrough").get!(    PassThrough,    false),
		getUDA!(T, TypeOption, "binding").get!(        Binding,        false),
		getUDA!(T, TypeOption, "assignChar").get!(     AssignChar,     '='),
		getUDA!(T, TypeOption, "arraySeparator").get!( ArraySeparator, ','),
		getUDA!(T, TypeOption, "endOfOptions").get!(   EndOfOptions,   "--"),
		getUDA!(T, TypeOption, "optShort").get!(       OptShort,       ["-"]),
		getUDA!(T, TypeOption, "optLong").get!(        OptLong,        ["--"])
	);
}

@safe unittest
{
	@help("xxx_help_xxx")
	struct Dat1{}
	static assert(TypeOptionOf!Dat1.help == "xxx_help_xxx");
	
	@caseSensitive()
	struct Dat2{}
	static assert(!TypeOptionOf!Dat1.caseSensitive);
	static assert(TypeOptionOf!Dat2.caseSensitive);
	
	@passThrough()
	struct Dat3{}
	static assert(!TypeOptionOf!Dat3.caseSensitive);
	static assert(TypeOptionOf!Dat3.passThrough);
	
	@assignChar(':')
	@arraySeparator()
	struct Dat4{}
	static assert(!TypeOptionOf!Dat4.passThrough);
	static assert(TypeOptionOf!Dat4.assignChar == ':');
	static assert(TypeOptionOf!Dat4.arraySeparator == ',');
	
	@assignChar()
	@arraySeparator('|')
	struct Dat5{}
	static assert(TypeOptionOf!Dat5.assignChar == '=');
	static assert(TypeOptionOf!Dat5.arraySeparator == '|');
	
	@typeOption("xxxTESTxxx")
	struct Dat6{}
	static assert(TypeOptionOf!Dat6.help == "xxxTESTxxx");
}


struct Opt
{
	string option;
}

struct Req
{
}

struct ConvBy(alias fn)
{
}

// isXXXX
enum bool isConvBy(alias uda) = isInstanceOf!(ConvBy, uda);
// hasXXXX
enum bool hasConvBy(alias symbol) = Filter!(isConvBy, __traits(getAttributes, symbol)).length > 0;
// getXXXX
template getConvBy(alias value)
{
	static if (isConvBy!value)
	{
		// UDAから関数を取り出す
		alias getConvBy = TemplateArgsOf!value[0];
	}
	else
	{
		// シンボルからUDAを取り出す
		alias uda = Filter!(isConvBy, __traits(getAttributes, value))[0];
		// UDAから関数を取り出す
		alias getConvBy = TemplateArgsOf!uda[0];
	}
}



struct Ignore
{
}

// isXXXX
enum bool isIgnore(alias uda) = is(uda : Ignore);
// hasXXXX
enum bool hasIgnore(alias symbol) = Filter!(isIgnore, __traits(getAttributes, symbol)).length > 0;


struct Option
{
	string option;
	string help;
	bool   required;
	
	dchar[] shortOptions() const @property
	{
		import std.algorithm, std.array;
		return option.splitter('|').filter!(a => a.length == 1).map!(a=>cast(dchar)a[0]).array;
	}
	string[] longOptions() const @property
	{
		import std.algorithm, std.array;
		return option.splitter('|').filter!(a => a.length > 1).array;
	}
	
}

template OptionOf(alias Type, string memberName)
{
	enum OptionOf = Option(
		getUDA!(__traits(getMember, Type, memberName), Option, "option").get!(  Opt,  null),
		getUDA!(__traits(getMember, Type, memberName), Option, "help").get!(    Help, null),
		getUDA!(__traits(getMember, Type, memberName), Option, "required").get!(Req,  false)
	);
}

@safe unittest
{
	struct Dat1{
		@opt("xxx_opt_xxx")
		string m1;
		@opt("aaa") @help("xxxxxx")
		string m2;
		@option("bbb", "yyyyyy")
		string m3;
		@ignore
		string m4;
	}
	static assert(OptionOf!(Dat1, "m1").option == "xxx_opt_xxx");
	static assert(OptionOf!(Dat1, "m2").option == "aaa");
	static assert(OptionOf!(Dat1, "m2").help   == "xxxxxx");
	static assert(OptionOf!(Dat1, "m3").option == "bbb");
	static assert(OptionOf!(Dat1, "m3").help   == "yyyyyy");
	static assert(OptionOf!(Dat1, "m4").help   == "");
	static assert(OptionOf!(Dat1, "m4").option == "");
}

void assignData(string memberName, T)(ref T dat, OptPrefix prefix, string arg) @safe
{
	import std.conv, std.exception, std.array;
	alias MemberType = typeof(__traits(getMember, dat, memberName));
	static if (hasIgnore!(__traits(getMember, dat, memberName)))
	{
		// 何もしない
	}
	else static if (hasConvBy!(__traits(getMember, dat, memberName)))
	{
		// convByで変換用の関数が指定されている
		alias proxyFunc = getConvBy!(__traits(getMember, dat, memberName));
		static if (__traits(compiles, {__traits(getMember, dat, memberName) = proxyFunc(arg);}))
		{
			__traits(getMember, dat, memberName) = proxyFunc(arg);
		}
		else static if (__traits(compiles, {proxyFunc(__traits(getMember, dat, memberName), arg);}))
		{
			proxyFunc(__traits(getMember, dat, memberName), arg);
		}
		else static if (__traits(compiles, {proxyFunc(dat, arg);}))
		{
			proxyFunc(dat, arg);
		}
		else
		{
			static assert(0, "Invalid convBy function.");
		}
	}
	else static if (is(MemberType == bool))
	{
		// 真偽値
		__traits(getMember, dat, memberName) =
			arg.length == 0 ? true : to!MemberType(arg);
	}
	else static if (is(MemberType == string))
	{
		// 文字列
		__traits(getMember, dat, memberName) = arg;
	}
	else static if (is(MemberType == U[], U))
	{
		// 配列
		auto typeOpt = TypeOptionOf!T;
		if (arg.length == 0)
		{
			__traits(getMember, dat, memberName) = null;
		}
		else if (arg.length >= 2 && arg[0] == '[' && arg[$-1] == ']')
		{
			__traits(getMember, dat, memberName) = to!MemberType(arg);
		}
		else
		{
			auto splitted = arg.split(typeOpt.arraySeparator);
			if (splitted.length > 1)
			{
				foreach (a; splitted)
					__traits(getMember, dat, memberName) ~= to!U(a);
			}
			else
			{
				__traits(getMember, dat, memberName) ~= to!U(arg);
			}
		}
	}
	else static if (is(MemberType == V[K], K, V))
	{
		// 連想配列
		auto typeOpt = TypeOptionOf!T;
		if (arg.length == 0)
		{
			__traits(getMember, dat, memberName) = null;
		}
		else if (arg.length >= 2 && arg[0] == '[' && arg[$-1] == ']')
		{
			__traits(getMember, dat, memberName) = to!MemberType(arg);
		}
		else
		{
			void set(string kvStr)
			{
				auto kv = kvStr.split(typeOpt.assignChar);
				if (kv.length == 2)
				{
					auto k = kv[0].to!K;
					if (kv[1].length == 0)
					{
						if (k in __traits(getMember, dat, memberName))
							__traits(getMember, dat, memberName).remove(k);
					}
					else
						__traits(getMember, dat, memberName)[k] = kv[1].to!V;
				}
				else
					__traits(getMember, dat, memberName)[kvStr.to!K] = V.init;
			}
			auto splitted = arg.split(typeOpt.arraySeparator);
			if (splitted.length > 1)
			{
				foreach (a; splitted)
					set(a);
			}
			else
			{
				set(arg);
			}
		}
	}
	else static if (__traits(compiles, to!MemberType(arg)))
	{
		// 変換可能
		__traits(getMember, dat, memberName) = to!MemberType(arg);
	}
	else static if (isCallable!(__traits(getMember, dat, memberName)))
	{
		static if (__traits(compiles, __traits(getMember, dat, memberName)(
			prefix.type == OptPrefix.Type.shortOpt, arg)))
		{
			// void function(bool shortPrefix, string arg)
			__traits(getMember, dat, memberName)(
				prefix.type == OptPrefix.Type.shortOpt, arg);
		}
		else static if (__traits(compiles, __traits(getMember, dat, memberName)(prefix.prefix, arg)))
		{
			// void function(string prefix, string arg)
			__traits(getMember, dat, memberName)(prefix.prefix, arg);
		}
		else static if (__traits(compiles, __traits(getMember, dat, memberName)(arg)))
		{
			// void function(string arg)
			__traits(getMember, dat, memberName)(arg);
		}
		else static if (__traits(compiles, __traits(getMember, dat, memberName)(true)))
		{
			// void function(bool enabled)
			__traits(getMember, dat, memberName)(
				arg.length == 0 ? true : arg.to!bool());
		}
		else static if (__traits(compiles, __traits(getMember, dat, memberName)()))
		{
			// void function()
			__traits(getMember, dat, memberName)();
		}
		else
		{
			static assert(0, "Cannot solve argument.");
		}
	}
	else
	{
		static assert(0, "Cannot solve argument.");
	}
}

@safe unittest
{
	import std.math;
	auto prefixLong1  = OptPrefix(OptPrefix.Type.longOpt,  "--");
	auto prefixLong2  = OptPrefix(OptPrefix.Type.longOpt,  "/");
	auto prefixShort1 = OptPrefix(OptPrefix.Type.shortOpt, "-");
	auto prefixShort2 = OptPrefix(OptPrefix.Type.shortOpt, "/");
	struct Dat
	{
		string arg;
		bool   enabled;
		int    i32Dat;
		float  f32Dat;
		string[]       ary1;
		uint[]         ary2;
		string[string] aa1;
		uint[string]   aa2;
		float[uint]    aa3;
		void foo1() { enabled = true; }
		void foo2(bool b) { enabled = b; }
		void foo3(string x) { arg = x; }
		void foo4(string prefix, string x) in(prefix == "--") { arg = x; }
		void foo5(string prefix, string x) in(prefix == "-")  { arg = x; }
	}
	Dat dat;
	dat.assignData!"arg"(prefixLong1, "xxx");
	assert(dat.arg == "xxx");
	dat.assignData!"enabled"(prefixLong1, "true");
	assert(dat.enabled == true);
	dat.assignData!"enabled"(prefixLong1, "false");
	assert(dat.enabled == false);
	dat.assignData!"enabled"(prefixLong1, "");
	assert(dat.enabled == true);
	dat.assignData!"i32Dat"(prefixLong1, "512");
	assert(dat.i32Dat == 512);
	dat.assignData!"f32Dat"(prefixLong1, "12.5e-2");
	assert(dat.f32Dat == 12.5e-2f);
	
	dat.assignData!"ary1"(prefixLong1, "aaa");
	assert(dat.ary1 == ["aaa"]);
	dat.assignData!"ary1"(prefixLong1, "");
	assert(dat.ary1.length == 0);
	dat.assignData!"ary1"(prefixLong1, "aaa");
	dat.assignData!"ary1"(prefixLong1, "bbb");
	assert(dat.ary1 == ["aaa", "bbb"]);
	dat.assignData!"ary1"(prefixLong1, "ccc,ddd");
	assert(dat.ary1 == ["aaa", "bbb", "ccc", "ddd"]);
	dat.assignData!"ary1"(prefixLong1, `["xxx", "yyy", "zzz"]`);
	assert(dat.ary1 == ["xxx", "yyy", "zzz"]);
	
	dat.assignData!"ary2"(prefixLong1, "12");
	dat.assignData!"ary2"(prefixLong1, "1,2");
	dat.assignData!"ary2"(prefixLong1, "3");
	assert(dat.ary2 == [12,1,2,3]);
	dat.assignData!"ary2"(prefixLong1, "");
	assert(dat.ary2.length == 0);
	dat.assignData!"ary2"(prefixLong1, "1");
	dat.assignData!"ary2"(prefixLong1, `[111, 222, 333]`);
	assert(dat.ary2 == [111, 222, 333]);
	
	dat.assignData!"aa1"(prefixLong1, "aa=aaa");
	dat.assignData!"aa1"(prefixLong1, "bb=bbb,cc=ccc");
	dat.assignData!"aa1"(prefixLong1, "dd=ddd");
	assert(dat.aa1["aa"] == "aaa");
	assert(dat.aa1["bb"] == "bbb");
	assert(dat.aa1["cc"] == "ccc");
	assert(dat.aa1["dd"] == "ddd");
	dat.assignData!"aa1"(prefixLong1, "aa=");
	assert("aa" !in dat.aa1);
	assert("bb" in dat.aa1);
	dat.assignData!"aa1"(prefixLong1, "aa");
	assert("aa" in dat.aa1);
	assert(dat.aa1["aa"].length == 0);
	dat.assignData!"aa1"(prefixLong1, "");
	assert(dat.aa1 is null);
	dat.assignData!"aa1"(prefixLong1, "aa=aaa");
	dat.assignData!"aa1"(prefixLong1, `["xx":"xxx", "yy":"yyy", "zz":"zzz"]`);
	assert(dat.aa1["xx"] == "xxx");
	assert(dat.aa1["yy"] == "yyy");
	assert(dat.aa1["zz"] == "zzz");
	
	dat.assignData!"aa2"(prefixLong1, "aa=111");
	dat.assignData!"aa2"(prefixLong1, "bb=222,cc=333");
	dat.assignData!"aa2"(prefixLong1, "dd=444");
	assert(dat.aa2["aa"] == 111);
	assert(dat.aa2["bb"] == 222);
	assert(dat.aa2["cc"] == 333);
	assert(dat.aa2["dd"] == 444);
	dat.assignData!"aa2"(prefixLong1, "aa=");
	assert("aa" !in dat.aa2);
	assert("bb" in dat.aa2);
	dat.assignData!"aa2"(prefixLong1, "aa");
	assert("aa" in dat.aa2);
	assert(dat.aa2["aa"] == 0);
	dat.assignData!"aa2"(prefixLong1, "");
	assert(dat.aa2 is null);
	dat.assignData!"aa2"(prefixLong1, "aa=1");
	dat.assignData!"aa2"(prefixLong1, `["xx":111, "yy":222, "zz":333]`);
	assert(dat.aa2["xx"] == 111);
	assert(dat.aa2["yy"] == 222);
	assert(dat.aa2["zz"] == 333);
	
	dat.assignData!"aa3"(prefixLong1, "2=4.0");
	dat.assignData!"aa3"(prefixLong1, "3=8.0,4=16.0");
	dat.assignData!"aa3"(prefixLong1, "5=32.0");
	assert(dat.aa3[2] == 4.0f);
	assert(dat.aa3[3] == 8.0f);
	assert(dat.aa3[4] == 16.0f);
	assert(dat.aa3[5] == 32.0f);
	dat.assignData!"aa3"(prefixLong1, "2=");
	assert(2 !in dat.aa3);
	assert(3 in dat.aa3);
	dat.assignData!"aa3"(prefixLong1, "2");
	assert(2 in dat.aa3);
	assert(dat.aa3[2].isNaN);
	dat.assignData!"aa3"(prefixLong1, "");
	assert(dat.aa3 is null);
	dat.assignData!"aa3"(prefixLong1, "2=0.5");
	dat.assignData!"aa3"(prefixLong1, `[2:0.5, 3:0.25, 4:0.125]`);
	assert(dat.aa3[2] == 0.5f);
	assert(dat.aa3[3] == 0.25f);
	assert(dat.aa3[4] == 0.125f);
	
	dat.enabled = false;
	dat.assignData!"foo1"(prefixLong1, "");
	assert(dat.enabled);
	
	dat.enabled = false;
	dat.assignData!"foo2"(prefixLong1, "true");
	assert(dat.enabled);
	dat.assignData!"foo2"(prefixLong1, "false");
	assert(!dat.enabled);
	
	dat.assignData!"foo3"(prefixLong1, "asdf");
	assert(dat.arg == "asdf");
	
	dat.assignData!"foo4"(prefixLong1, "qwer");
	assert(dat.arg == "qwer");
	
	dat.assignData!"foo5"(prefixShort1, "zcxv");
	assert(dat.arg == "zcxv");
}

template getHelpString(T, size_t displayWidth = 80)
{
	string get() pure @safe
	{
		import std.algorithm, std.array, std.range, std.string, std.conv;
		enum TypeOption typeOpt = TypeOptionOf!T;
		enum helpStrHead = (typeOpt.help ~ "\n").splitLines.map!(a => a.wrap(displayWidth)).join();
		string helpStr = helpStrHead;
		
		string[] optLongs;
		enum isNotThis(string name)        = name != "this";
		enum allMembers                    = Filter!(isNotThis, __traits(allMembers, T));
		enum hasHelp(string memberName)    = OptionOf!(T, memberName).help.length > 0;
		enum getAllMembers(T)              = Filter!(hasHelp, allMembers);
		enum getOption(string memberName)  = OptionOf!(T, memberName);
		enum getHelp(string memberName)    = getOption!memberName.help;
		enum getOpts(string memberName)    = getOption!memberName.longOptions.length > 0
			? getOption!memberName.longOptions[0]
			: memberName;
		enum helpStrings                   = [staticMap!(getHelp,   getAllMembers!T)] ~ ["Display this help message."];
		enum optNames                      = [staticMap!(getOpts,   getAllMembers!T)] ~ ["help"];
		enum optNamesMaxLen                = optNames.maxElement().length;
		enum optShortPrefix = typeOpt.optShort[0];
		enum optLongPrefix  = typeOpt.optLong[0];
		
		static assert(optNames.length == helpStrings.length);
		static assert([getAllMembers!T].length + 1 == helpStrings.length);
		
		static foreach (i, memberName; [getAllMembers!T])
		{{
			enum sOp = getOption!(memberName).shortOptions;
			enum lOp = optNames[i];
			enum shortOpt = sOp.length > 0 ? optShortPrefix ~ to!string([sOp[0]]) : "  ";
			enum longOpt  = optLongPrefix ~ lOp;
			enum optLen   = 1 + shortOpt.length + 1 + optLongPrefix.length + optNamesMaxLen + 1;
			enum helpLen  = displayWidth - optLen;
			enum valHelpLines = helpStrings[i].wrap(helpLen).splitLines();
			enum valFirstLine = " " ~ shortOpt
				~ " " ~ longOpt.leftJustify(optLongPrefix.length + optNamesMaxLen)
				~ " " ~ valHelpLines[0];
			enum valFllowingLines = valHelpLines[1..$].map!(a => " ".repeat(optLen).join ~ a).array;
			enum valHelpLinesJoined = join([valFirstLine] ~ valFllowingLines, "\n");
			helpStr ~= valHelpLinesJoined ~ "\n";
		}}
		
		{
			// -h --help
			enum optLen   = 1 + optShortPrefix.length + 1 + 1 + optLongPrefix.length + optNamesMaxLen + 1;
			enum helpLen  = displayWidth - optLen;
			enum valHelpLines = helpStrings[$-1].wrap(helpLen).splitLines();
			enum valFirstLine = " " ~ optShortPrefix ~ "h"
				~ " " ~ optLongPrefix ~ "help".leftJustify(optNamesMaxLen)
				~ " " ~ valHelpLines[0];
			enum valFllowingLines = valHelpLines[1..$].map!(a => " ".repeat(optLen).join ~ a).array;
			enum valHelpLinesJoined = join([valFirstLine] ~ valFllowingLines, "\n");
			helpStr ~= valHelpLinesJoined;
		}
		return helpStr;
	}
	enum string getHelpString = get();
}

@safe unittest
{
	import std.string;
	@help("aaaaa bbbbb ccccc ddddd eeeee fffff ggggg hhhhh iiiii jjjjj kkkkk lllll mmmmm "
		~ "nnnnn ooooo ppppp.\n")
	struct Dat
	{
		@help("xxx")
		string value;
		
		string nonHelpedValue;
		
		@opt("a|aaaa") @help("xxxxi32valxxxx")
		int i32value;
		
		@opt("f|ff")
		@help("qqqqq aaaaa wwwww sssss eeeee ddddd rrrrr fffff ttttt ggggg yyyyy "
			~"hhhhh uuuuu jjjjj iiiii kkkkk.")
		int f32value;
	}
	string helpStr;
	helpStr = getHelpString!Dat;
	assert(helpStr.length > 0);
	assert(helpStr == `
		aaaaa bbbbb ccccc ddddd eeeee fffff ggggg hhhhh iiiii jjjjj kkkkk lllll mmmmm
		nnnnn ooooo ppppp.
		
		    --value xxx
		 -a --aaaa  xxxxi32valxxxx
		 -f --ff    qqqqq aaaaa wwwww sssss eeeee ddddd rrrrr fffff ttttt ggggg yyyyy
		            hhhhh uuuuu jjjjj iiiii kkkkk.
		 -h --help  Display this help message.
		`.chompPrefix("\n").outdent.chomp);
}

public:

/// 
Help help(string str) pure nothrow @nogc @safe
{
	return Help(str);
}

///
CaseSensitive caseSensitive() pure nothrow @nogc @safe
{
	return CaseSensitive.init;
}

///
PassThrough passThrough() pure nothrow @nogc @safe
{
	return PassThrough.init;
}

///
Binding binding() pure nothrow @nogc @safe
{
	return Binding.init;
}

///
AssignChar assignChar(dchar c = '=') pure nothrow @nogc @safe
{
	return AssignChar(c);
}
///
ArraySeparator arraySeparator(dchar c = ',') pure nothrow @nogc @safe
{
	return ArraySeparator(c);
}

///
EndOfOptions endOfOptions(string str)
{
	return EndOfOptions(str);
}

///
Opt opt(string str) pure nothrow @nogc @safe
{
	return Opt(str);
}

///
Req required() pure nothrow @nogc @safe
{
	return Req.init;
}

///
OptShort optShort(string[] str...) pure nothrow @safe
{
	return OptShort(str.dup);
}

///
OptLong optLong(string[] str...) pure nothrow @safe
{
	return OptLong(str.dup);
}

///
alias convBy(alias fn) = ConvBy!fn;

///
alias ignore = Ignore;

///
TypeOption typeOption(
	string   help           = null,
	bool     caseSensitive  = false,
	bool     passThrough    = false,
	bool     binding        = false,
	dchar    assignChar     = '=',
	dchar    arraySeparator = ',',
	string   endOfOptions   = "--",
	string[] shortOpt       = ["-"],
	string[] longOpt        = ["--"]) pure nothrow @nogc @safe
{
	return TypeOption(
		help, caseSensitive, passThrough, binding, assignChar,
		arraySeparator, endOfOptions, shortOpt, longOpt);
}

///
Option option(
	string opt,
	string help    = null,
	bool required  = false) pure nothrow @nogc @safe
{
	return Option(opt, help, required);
}

///
class ParseOptException: Exception
{
	import std.exception: basicExceptionCtors;
	mixin basicExceptionCtors;
}


///
struct HelpInformation
{
	///
	string help;
	
	///
	bool wanted;
	
	///
	T opCast(T)() pure nothrow @nogc const
	if (is(T == bool))
	{
		return wanted;
	}
}

private struct ArgData
{
	size_t[]  idx;
	OptPrefix prefix;
	string    key;
	string    data;
}

// step1: 
private ArgData[] _parseArgsStep1(string[] args,
	in TypeOption typeOpt, in OptPrefix[] optPrefices) pure @safe
{
	import std.algorithm, std.string;
	ArgData[] ret;
	// 引数をプリフィックスとアサインの記号で分類
	for (size_t i = 1; i < args.length; ++i)
	{
		auto idxPrefix = optPrefices.countUntil!(a => args[i].startsWith(a.prefix));
		auto foundPrefix = idxPrefix < optPrefices.length;
		if (foundPrefix)
		{
			// prefix matched
			auto optPrefix   = optPrefices[idxPrefix];
			auto arg         = args[i][optPrefix.prefix.length..$];
			if (arg.length > 0)
			{
				if (optPrefix.type == OptPrefix.Type.shortOpt
					&& !typeOpt.binding)
				{
					if (arg.length > 2 && arg[1] == typeOpt.assignChar)
					{
						ret ~= ArgData([i], optPrefix, arg[0..1], arg[2..$]);
					}
					else
					{
						string optArg    = arg.length > 1 ? arg[0 .. 1] : arg;
						string assignArg = arg.length > 1 ? arg[1 .. $] : null;
						ret ~= ArgData([i], optPrefix, optArg, assignArg);
					}
				}
				else
				{
					auto idxSep      = arg.countUntil(typeOpt.assignChar);
					auto foundSep    = idxSep < arg.length;
					string optArg    = foundSep ? arg[0 .. idxSep]   : arg;
					string assignArg = foundSep ? arg[idxSep+1 .. $] : null;
					ret ~= ArgData([i], optPrefix, optArg, assignArg);
				}
			}
			else
			{
				ret ~= ArgData([i], optPrefix, null, null);
			}
		}
		else if (args[i] != typeOpt.endOfOptions)
		{
			// non-prefix
			ret ~= ArgData([i], OptPrefix.init, args[i], null);
		}
		else
		{
			// end of options
			break;
		}
	}
	return ret;
}

// step2
private ArgData[] _parseArgsStep2(ArgData[] args, string[] boolArgs) pure @safe
{
	import std.algorithm;
	ArgData[] ret;
	for (size_t i = 0; i < args.length; ++i)
	{
		if (args[i].prefix.type != OptPrefix.Type.none)
		{
			// prefix
			if (args[i].data is null
				&& (i + 1 < args.length)
				&& args[i + 1].prefix.type == OptPrefix.Type.none
				&& !boolArgs.canFind!(a => args[i].key))
			{
				// アサイン記号がなくて、次の引数にプリフィックスがなく、bool型でもない
				ret ~= ArgData(args[i].idx ~ args[i + 1].idx, args[i].prefix, args[i].key, args[i + 1].key);
				++i;
				continue;
			}
		}
		else
		{
			// none prefix
			// pass-through
		}
		ret ~= args[i];
	}
	return ret;
}

///
HelpInformation parseOptions(T)(ref string[] args, ref T dat) @safe
{
	import std.algorithm, std.array, std.exception, std.conv;
	enum TypeOption typeOptData = TypeOptionOf!T;
	enum optPreficesDat = sortPrefix(typeOptData.optShort, typeOptData.optLong);
	static immutable typeOpt = typeOptData;
	static immutable optPrefices = optPreficesDat;
	string[] passedArgs = [args[0]];
	bool helpWanted;
	
	enum getOption(string name)        = OptionOf!(T, name);
	enum isRequired(string name)       = getOption!name.required;
	enum isBoolMember(string name)     = is(typeof(__traits(getMember, T, name)) == bool);
	enum isNotThis(string name)        = name != "this";
	enum allMembers                    = Filter!(isNotThis, __traits(allMembers, T));
	enum getRequiredMembers(T)         = Filter!(isRequired, allMembers);
	enum getRequiredOptions(T)         = staticMap!(getOption, getRequiredMembers!T);
	enum getBooleanMembers(T)          = Filter!(isBoolMember, allMembers);
	enum getBooleanOptions(T)          = staticMap!(getOption, getBooleanMembers!T);
	enum getOptionArgs(Option[] opt)   = opt.map!(a => a.longOptions ~ a.shortOptions.map!(a => a.to!string).array).join();
	enum getBooleanArgs(T)             = getOptionArgs!([getBooleanOptions!T]);
	auto requiredOptions               = [getRequiredOptions!T];
	
	ArgData[] argData;
	argData = _parseArgsStep1(args, typeOpt, optPrefices);
	argData = _parseArgsStep2(argData, getBooleanArgs!T);
	
	void assignMember(string memberName)(OptPrefix prefix, string arg, ref bool matched)
	{
		matched = true;
		dat.assignData!memberName(prefix, arg);
		static if (getOption!memberName.required)
			requiredOptions = requiredOptions.remove!(a => a == memberName);
	}
	foreach (arg; argData)
	{
		string passedArg;
		bool argMatched;
		if (arg.prefix.type == OptPrefix.Type.shortOpt
			&& typeOpt.binding)
		{
			// short prefix
			foreach (argOne; arg.key)
			{
				bool argOneMached;
				static foreach (memberName; allMembers)
				{{
					enum Option memberOpt = OptionOf!(T, memberName);
					enum dchar[] shortOptions = memberOpt.shortOptions();
					if (shortOptions.canFind(argOne))
						assignMember!memberName(arg.prefix, arg.data, argOneMached);
				}}
				if (!argOneMached && argOne == 'h')
				{
					argOneMached = true;
					helpWanted = true;
				}
				if (!argOneMached)
					passedArg ~= argOne;
			}
			if (typeOpt.passThrough && passedArg.length)
			{
				passedArgs ~= arg.data.length > 0
					? [arg.prefix.prefix ~ passedArg ~ typeOpt.assignChar.to!string ~ arg.data]
					: [arg.prefix.prefix ~ passedArg];
			}
		}
		else if (arg.prefix.type == OptPrefix.Type.shortOpt
			&& !typeOpt.binding)
		{
			// no-binding short prefix
			static foreach (memberName; allMembers)
			{{
				enum memberOpt = OptionOf!(T, memberName);
				enum dchar[] shortOptions = memberOpt.shortOptions();
				static if (shortOptions.length > 0)
				{
					if (shortOptions.canFind(arg.key))
					{
						argMatched = true;
						assignMember!memberName(arg.prefix, arg.data, argMatched);
					}
				}
			}}
			if (!argMatched && arg.key == "h")
			{
				argMatched = true;
				helpWanted = true;
			}
			if (!argMatched)
				passedArgs ~= arg.idx.map!(i => args[i]).array;
		}
		else if (arg.prefix.type == OptPrefix.Type.longOpt)
		{
			static foreach (memberName; allMembers)
			{{
				enum memberOpt = OptionOf!(T, memberName);
				enum string[] longOptions = memberOpt.longOptions();
				static if (longOptions.length > 0)
				{
					if (longOptions.canFind(arg.key))
						assignMember!memberName(arg.prefix, arg.data, argMatched);
				}
				else
				{
					if (memberName == arg.key)
						assignMember!memberName(arg.prefix, arg.data, argMatched);
				}
			}}
			if (!argMatched && arg.key == "help")
			{
				argMatched = true;
				helpWanted = true;
			}
			if (!argMatched)
				passedArgs ~= arg.idx.map!(i => args[i]).array;
		}
		else
		{
			// none prefix
			static foreach (memberName; allMembers)
			{{
				enum memberOpt = OptionOf!(T, memberName);
				enum string[] longOptions = memberOpt.longOptions();
				static if (longOptions.length > 0)
				{
					if (longOptions.canFind(arg.key))
						assignMember!memberName(arg.prefix, arg.data, argMatched);
				}
				else
				{
					if (memberName == arg.key)
						assignMember!memberName(arg.prefix, arg.data, argMatched);
				}
			}}
			if (!argMatched && arg.key == "help")
			{
				argMatched = true;
				helpWanted = true;
			}
			if (!argMatched)
				passedArgs ~= arg.idx.map!(i => args[i]).array;
		}
		// 全部のメンバーをチェックしたけど何も見つからない
		static if (!typeOpt.passThrough)
		{
			argMatched.enforce!ParseOptException("Unrecognized options: "~arg.key);
		}
	}
	enforce!ParseOptException(requiredOptions.length == 0, "Less arguments...");
	args = passedArgs;
	return helpWanted
		? HelpInformation(getHelpString!T, true)
		: HelpInformation.init;
}

///
@safe unittest
{
	import std.exception;
	struct Dat
	{
		@opt("a|arg")
		string value;
		
		@opt("b|arg2")
		int intValue;
	}
	Dat dat;
	string[] args;
	args = ["xxx", "-a=vvv"];
	args.parseOptions(dat);
	assert(dat.value == "vvv");
	
	dat = Dat.init;
	args = ["xxx", "-ac=vvv"];
	args.parseOptions(dat);
	assert(dat.value == "c=vvv");
	
	dat = Dat.init;
	args = ["xxx", "-a=vvv", "--arg2=123"];
	args.parseOptions(dat);
	assert(dat.intValue == 123);
}

///
@safe unittest
{
	auto args = ["prog", "--foo", "-b"];
	
	@help("Some information about the program.")
	struct Dat
	{
		@option("foo|f", "Some information about foo.")
		bool foo;
		
		@option("bar|b", "Some help message about bar.")
		bool bar;
	}
	
	Dat dat;
	if (auto helpWanted = args.parseOptions(dat))
	{
		import std.stdio;
		writeln(helpWanted.help);
		assert(0);
	}
	
	assert(dat.foo);
	assert(dat.bar);
}

///
@safe unittest
{
	import std.exception : assertThrown;
	string[] args = ["program", "-a"];
	@passThrough
	struct Dat
	{
		@(.opt("a"))
		bool opt;
	}
	Dat dat;
	args.parseOptions(dat);
	assert(dat.opt);
	
	@caseSensitive
	struct Dat2
	{
		@help("help string")
		@(.opt("a"))
		bool opt;
	}
	Dat2 dat2;
	args = ["program", "-a"];
	args.parseOptions(dat2);
	assert(dat2.opt);
	
	struct Dat3
	{
		@help("forgot to put a string")
		@(.opt("a"))
		bool opt;
	}
	Dat3 dat3;
	args = ["program", ""];
	assertThrown(
		args.parseOptions(dat3));
}

/// This behavior is different from Phobos' std.getopt.
@safe unittest
{
	import std.algorithm.searching : startsWith;
	@arraySeparator(',')
	struct Dat
	{
		@opt("m")
		string[string] mapping;
	}
	Dat dat;
	string[] args = ["testProgram", "-m", "a=b,c=\"d,e,f\""];
	// getopt may thrown but parseOptions is not
	args.parseOptions(dat);
	assert("a" in dat.mapping);
	assert("c" in dat.mapping);
	assert("e" in dat.mapping);
	assert("f\"" in dat.mapping);
	assert(dat.mapping["a"] == "b");
	assert(dat.mapping["c"] == "\"d");
	assert(dat.mapping["e"] == null);
	assert(dat.mapping["f\""] == null);
}

///
@safe unittest
{
	import std.conv;
	
	@arraySeparator(',')
	struct Dat
	{
		@opt("n|name")
		string[] names;
	}
	Dat dat;
	auto args = ["program.name", "-nfoo,bar,baz"];
	args.parseOptions(dat);
	assert(dat.names == ["foo", "bar", "baz"], to!string(dat.names));

	dat = Dat.init;
	args = ["program.name", "-n", "foo,bar,baz"];
	args.parseOptions(dat);
	assert(dat.names == ["foo", "bar", "baz"], to!string(dat.names));

	dat = Dat.init;
	args = ["program.name", "--name=foo,bar,baz"];
	args.parseOptions(dat);
	assert(dat.names == ["foo", "bar", "baz"], to!string(dat.names));

	dat = Dat.init;
	args = ["program.name", "--name", "foo,bar,baz"];
	args.parseOptions(dat);
	assert(dat.names == ["foo", "bar", "baz"], to!string(dat.names));
}

///
@safe unittest
{
	import std.conv;
	
	struct Dat
	{
		@opt("values|v")
		int[string] values;
		
		void hogehoge(string x) /+ pure but not annotation +/ { }
	}
	Dat dat;
	
	dat.values = dat.values.init;
	auto args = ["program.name", "-vfoo=0,bar=1,baz=2"];
	args.parseOptions(dat);
	assert(dat.values == ["foo":0, "bar":1, "baz":2], to!string(dat.values));
	
	dat.values = dat.values.init;
	args = ["program.name", "-v", "foo=0,bar=1,baz=2"];
	args.parseOptions(dat);
	assert(dat.values == ["foo":0, "bar":1, "baz":2], to!string(dat.values));
	
	dat.values = dat.values.init;
	args = ["program.name", "--values=foo=0,bar=1,baz=2"];
	args.parseOptions(dat);
	assert(dat.values == ["foo":0, "bar":1, "baz":2], to!string(dat.values));
	
	dat.values = dat.values.init;
	args = ["program.name", "--values", "foo=0,bar=1,baz=2"];
	// call from pure
	() pure {
		args.parseOptions(dat);
	} ();
	assert(dat.values == ["foo":0, "bar":1, "baz":2], to!string(dat.values));
	
}

///
@safe unittest
{
	import std.conv, std.math;
	static int xxxxx = 10;
	
	struct Dat
	{
		@opt("foo")
		@convBy!(a => a ~ a)
		string valueStr;
		
		@ignore
		static void convBar(ref int dst, string src)
		{
			import std.conv;
			dst = to!int(src);
		}
		
		@ignore
		static void convHoge(ref Dat dst, string src)
		{
			import std.conv, std.range, std.array;
			auto v = to!int(src);
			dst.hogeLen = v;
			dst.hoge = repeat("hoge", v).join;
		}
		
		@opt("bar")
		@convBy!convBar
		int valueI32;
		
		float valueF32;
		
		@ignore
		size_t hogeLen;
		
		@convBy!convHoge
		string hoge;
		
		void fuga(string x) /+ impure +/
		{
			valueF32 += valueI32 + xxxxx;
			valueI32 += to!int(x);
		}
	}
	Dat dat;
	
	dat.valueStr = dat.valueStr.init;
	dat.valueI32 = dat.valueI32.init;
	dat.valueF32 = dat.valueF32.init;
	auto args = ["program.name", "--foo=aaa", "--bar=12345", "--valueF32=10", "--hoge=3", "--fuga=5"];
	args.parseOptions(dat);
	assert(dat.valueStr == "aaaaaa");
	assert(dat.valueI32 == 12345+5);
	assert(dat.valueF32.isClose(10.0f+12345 + 10));
	assert(dat.hogeLen == 3);
	assert(dat.hoge == "hogehogehoge");
}


///
@safe unittest
{
	import std.conv, std.math;
	
	@passThrough()
	struct Dat
	{
		@opt("foo")
		int foo;
		@opt("bar")
		string bar;
	}
	Dat dat;
	
	auto args = ["program.name", "--foo=10", "aaa", "--bar=12345", "--valueF32=10", "bbb", "--hoge=", "ccc", "--fuga=5"];
	args.parseOptions(dat);
	assert(dat.foo == 10);
	assert(dat.bar == "12345");
	assert(args == ["program.name", "aaa", "--valueF32=10", "bbb", "--hoge=", "ccc", "--fuga=5"]);
}

// #############################################################################
// MARK: コマンドライン引数の分割と組み立て
// #############################################################################

private import std.algorithm: all, any, canFind, each, filter, map, max, min, splitter, startsWith;
private import std.array: array, join, replace;
private import std.string: representation;

/*******************************************************************************
 * コマンドラインの分割結果の種類
 */
enum CommandLineParseTarget
{
	/// 起動したプログラムの `argv` に渡る引数
	argv,
	/// シェルが解析した引数。プログラムに渡すための変換をする前の値
	shell,
}

/*******************************************************************************
 * コマンドラインの分割に失敗したことを表す例外
 */
class CommandLineParseException: Exception
{
	/// 失敗した位置までに解析した引数。閉じていない引用符は、末尾で閉じたとみなす。
	string[] args;
	
	///
	this(string msg, string[] args, string file = __FILE__, size_t line = __LINE__,
	     Throwable next = null) pure nothrow @nogc @safe
	{
		super(msg, file, line, next);
		this.args = args;
	}
}

private bool _isBlank(char c) pure nothrow @nogc @safe
{
	return c == ' ' || c == '\t';
}

private size_t _skipBlanks(string src, size_t pos) pure nothrow @nogc @safe
{
	while (pos < src.length && _isBlank(src[pos]))
		pos++;
	return pos;
}

private string _repeatBackslash(size_t cnt) pure nothrow @safe
{
	auto ret = new char[cnt];
	ret[] = '\\';
	return ret.idup;
}

/*******************************************************************************
 * プログラム名より後ろを分割する
 * 
 * CommandLineToArgvW と C ランタイムの規則は、引用符の中の `""` の後で、
 * 引用符を閉じるかどうかだけが異なる。
 */
private string[] _splitWindowsArguments(string src, bool closesAfterDoubledQuote) pure nothrow @safe
{
	string[] ret;
	size_t pos = _skipBlanks(src, 0);
	while (pos < src.length)
	{
		string cur;
		bool quoted;
		while (pos < src.length && (quoted || !_isBlank(src[pos])))
		{
			if (src[pos] == '\\')
			{
				const start = pos;
				while (pos < src.length && src[pos] == '\\')
					pos++;
				const cnt = pos - start;
				// \ が特別な意味を持つのは、直後が " の場合だけ
				if (pos >= src.length || src[pos] != '"')
				{
					cur ~= src[start .. pos];
					continue;
				}
				cur ~= _repeatBackslash(cnt / 2);
				if (cnt % 2 != 0)
				{
					cur ~= '"';
					pos++;
				}
			}
			else if (src[pos] == '"')
			{
				pos++;
				if (quoted && pos < src.length && src[pos] == '"')
				{
					cur ~= '"';
					pos++;
					quoted = !closesAfterDoubledQuote;
				}
				else
				{
					quoted = !quoted;
				}
			}
			else
			{
				cur ~= src[pos++];
			}
		}
		ret ~= cur;
		pos = _skipBlanks(src, pos);
	}
	return ret;
}

/*******************************************************************************
 * `CommandLineToArgvW` の規則で、コマンドラインを引数に分割する
 * 
 * Windows の API は使用せず、どのプラットフォームでも同じ結果を返す。
 * - 先頭はプログラム名とみなし、2番目以降の引数とは異なる規則で分割する。
 *   引数だけを分割する場合は、`"a.exe " ~ args` のように、仮のプログラム名を付ける。
 * - 閉じていない引用符も受け付けるため、失敗しない。
 * - 空文字列に対しては、実際の API と異なり、空の配列を返す。
 * 
 * Params:
 *      args = コマンドライン
 * Returns:
 *      プログラム名を先頭とする引数の配列
 */
string[] parseCommandLineArgumentsWin32Api(string args) pure @safe
{
	if (args.length == 0)
		return null;
	size_t pos;
	string name;
	if (args[0] == '"')
	{
		pos = 1;
		while (pos < args.length && args[pos] != '"')
			pos++;
		name = args[1 .. pos];
	}
	else
	{
		// プログラム名だけは、空白とタブ以外の制御文字でも区切られる
		while (pos < args.length && args[pos] > ' ')
			pos++;
		name = args[0 .. pos];
	}
	return name ~ _splitWindowsArguments(args[min(pos + 1, $) .. $], true);
}

/// ditto
alias parseCommandLineArgumentsWindows = parseCommandLineArgumentsWin32Api;

///
@safe unittest
{
	assert(parseCommandLineArgumentsWin32Api(`"C:\my dir\a.exe" "b c" d\"e "f\\"`)
		== [`C:\my dir\a.exe`, "b c", `d"e`, `f\`]);
}

/*******************************************************************************
 * Visual C++ の C ランタイムの規則で、コマンドラインを引数に分割する
 * 
 * C/C++ で作られたプログラムの多くは、この規則で `main` の `argv` を受け取る。
 * 対象は UCRT (Visual Studio 2015 以降)とする。
 * `CommandLineToArgvW` とは、引用符の中の `""` と、プログラム名の引用符の扱いが異なる。
 * 閉じていない引用符も受け付けるため、失敗しない。
 * 
 * Params:
 *      args = コマンドライン。先頭はプログラム名とみなす
 * Returns:
 *      プログラム名を先頭とする引数の配列
 */
string[] parseCommandLineArgumentsMsCrt(string args) pure @safe
{
	if (args.length == 0)
		return null;
	size_t pos;
	string name;
	bool quoted;
	for (; pos < args.length && (quoted || !_isBlank(args[pos])); pos++)
	{
		if (args[pos] == '"')
		{
			quoted = !quoted;
		}
		else
		{
			name ~= args[pos];
		}
	}
	return name ~ _splitWindowsArguments(args[pos .. $], false);
}

///
@safe unittest
{
	assert(parseCommandLineArgumentsMsCrt(`a.exe "b""c" d`) == ["a.exe", `b"c`, "d"]);
	assert(parseCommandLineArgumentsWin32Api(`a.exe "b""c" d`) == ["a.exe", `b"c d`]);
}

// cmd と PowerShell が、引数の区切りとみなす Unicode の空白
private bool _isWideBlank(dchar c) pure nothrow @nogc @safe
{
	switch (c)
	{
	case ' ', '\t', '\v', '\f', '\u0085', '\u00A0', '\u1680':
	case '\u2000': .. case '\u200A':
	case '\u2028', '\u2029', '\u202F', '\u205F', '\u3000':
		return true;
	default:
		return false;
	}
}

// 不正な UTF-8 でも例外を投げずに、1文字を読む
private dchar _decodeAt(string src, ref size_t pos) pure @safe
{
	import std.typecons: Yes;
	import std.utf: decode;
	const start = pos;
	const c = decode!(Yes.useReplacementDchar)(src, pos);
	// decode は不正なバイトの後ろの文字まで読み進めることがあるため、1バイトだけ進める
	if (c == '\uFFFD' && src[start .. pos] != "\uFFFD")
		pos = start + 1;
	return c;
}

/*******************************************************************************
 * バッチファイルの `%0`、`%1`、…の規則で分割する
 */
private string[] _splitBatchArguments(string src) pure @safe
{
	string[] ret;
	string cur;
	bool quoted;
	for (size_t pos; pos < src.length; )
	{
		const start = pos;
		const c = _decodeAt(src, pos);
		if (c == '"')
			quoted = !quoted;
		if (quoted || !(_isWideBlank(c) || c == '\n' || c == '\u180E' || c == ',' || c == ';' || c == '='))
		{
			cur ~= src[start .. pos];
		}
		else if (cur.length != 0)
		{
			ret ~= cur;
			cur = null;
		}
		else
		{
			// 何もしない。連続する区切り文字は、1つの区切りとみなす
		}
	}
	if (cur.length != 0)
	{
		// 閉じていない引用符の中でも、コマンドラインの末尾の空白は取り除かれる
		if (ret.length != 0)
		{
			while (_isBlank(cur[$ - 1]))
				cur = cur[0 .. $ - 1];
		}
		ret ~= cur;
	}
	return ret;
}

/*******************************************************************************
 * cmd.exe の規則で、コマンドラインを引数に分割する
 * 
 * cmd の規則で `^` と引用符を処理した後、`target` に応じて分割する。
 * - 環境変数(`%VAR%`、`!VAR!`)は展開せず、元の文字のまま残す。
 * - 閉じていない引用符は受け付ける。
 * 
 * Params:
 *      args   = コマンドライン。先頭はプログラム名とみなす
 *      target = 分割結果の種類。
 *               `argv` では、起動したプログラムが受け取る引数を、`CommandLineToArgvW` の規則で求める。
 *               `shell` では、バッチファイルが `%0`、`%1`、…で受け取る引数を求める。
 *               引用符は残り、`,` `;` `=` でも区切られる。
 * Returns:
 *      プログラム名を先頭とする引数の配列
 * Throws:
 *      引用符の外に、演算子 (`&` `|` `<` `>`) かコマンドを区切る改行がある場合、
 *      `CommandLineParseException` を投げる
 */
string[] parseCommandLineArgumentsCmd(string args,
	CommandLineParseTarget target = CommandLineParseTarget.argv) pure @safe
{
	import std.string: indexOf;
	
	string line;
	string[] split()
	{
		return target == CommandLineParseTarget.shell
			? _splitBatchArguments(line)
			: parseCommandLineArgumentsWin32Api(line);
	}
	
	// リダイレクトの直前にある1桁の数字は、引数ではなくハンドルの番号になる
	bool endsWithHandle(size_t pos)
	{
		if (pos == 0 || args[pos - 1] < '0' || args[pos - 1] > '9')
			return false;
		if (pos == 1)
			return true;
		return " \t,;=\v\f".indexOf(args[pos - 2]) >= 0 && !(pos >= 3 && args[pos - 3] == '^');
	}
	
	bool isSpace(char c)
	{
		return _isBlank(c) || c == '\r' || c == '\n';
	}
	
	size_t skipCr(size_t pos)
	{
		while (pos < args.length && args[pos] == '\r')
			pos++;
		return pos;
	}
	
	size_t pos;
	while (pos < args.length && isSpace(args[pos]))
		pos++;
	bool quoted;
	while (pos < args.length)
	{
		const c = args[pos];
		if (c == '\r')
		{
			pos++;
			continue;
		}
		if (c == '\n')
		{
			if (!args[pos .. $].representation.all!(a => isSpace(a)))
				throw new CommandLineParseException("Unexpected line break in command line", split());
			break;
		}
		if (!quoted && c == '^')
		{
			pos = skipCr(pos + 1);
			if (pos < args.length && args[pos] == '\n')
				pos = skipCr(pos + 1);
			// ^ の次の1文字は、改行であっても通常の文字になる
			if (pos < args.length)
				line ~= args[pos++];
			continue;
		}
		if (!quoted && "&|<>".indexOf(c) >= 0)
		{
			if ((c == '<' || c == '>') && endsWithHandle(pos))
				line = line[0 .. $ - 1];
			throw new CommandLineParseException("Unexpected operator `" ~ c ~ "` in command line", split());
		}
		if (c == '"')
			quoted = !quoted;
		line ~= c;
		pos++;
	}
	return split();
}

///
@safe unittest
{
	assert(parseCommandLineArgumentsCmd(`a.exe "b c" d^&e,f`) == ["a.exe", "b c", "d&e,f"]);
	assert(parseCommandLineArgumentsCmd(`a.bat "b c" d^&e,f`, CommandLineParseTarget.shell)
		== ["a.bat", `"b c"`, "d&e", "f"]);
}

/*******************************************************************************
 * sh と bash のコマンドラインの構文解析
 */
private struct PosixCommandLineParser
{
private:
	// 引用符などが閉じていないことを表す位置
	enum size_t unclosed = size_t.max;
	
	string   _src;
	bool     _bash;
	size_t   _pos;
	string[] _args;
	string   _cur;
	bool     _exists;       // 引用符だけの空の引数を、引数がない状態と区別する
	bool     _plain = true; // 引用符もエスケープも含まない引数だけが、リダイレクトの番号になりうる
	
	void flush() pure @safe
	{
		if (_exists)
			_args ~= _cur;
		_cur = null;
		_exists = false;
		_plain = true;
	}
	
	noreturn fail(string msg) pure @safe
	{
		flush();
		throw new CommandLineParseException(msg, _args);
	}
	
	void begin() pure @safe
	{
		_exists = true;
		_plain = false;
	}
	
	// 開始の引用符の次から、閉じる引用符の次までを読み飛ばす
	size_t skipQuoted(size_t pos, char quote, bool escapes) pure @safe
	{
		for (; pos < _src.length; pos++)
		{
			if (escapes && _src[pos] == '\\')
			{
				pos++;
			}
			else if (_src[pos] == quote)
			{
				return pos + 1;
			}
			else
			{
				// 何もしない
			}
		}
		return unclosed;
	}
	
	size_t skipDoubleQuoted(size_t pos) pure @safe
	{
		while (pos < _src.length)
		{
			if (_src[pos] == '"')
				return pos + 1;
			size_t next = pos;
			if (_src[pos] == '\\')
			{
				next = pos + 2;
			}
			else if (_src[pos] == '`')
			{
				next = skipQuoted(pos + 1, '`', true);
			}
			else
			{
				next = skipExpansion(pos, true);
			}
			if (next == unclosed)
				return unclosed;
			pos = next == pos ? pos + 1 : next;
		}
		return unclosed;
	}
	
	// 展開の構文を読み飛ばす。該当しなければ pos を返す
	size_t skipExpansion(size_t pos, bool inDoubleQuote) pure @safe
	{
		import std.string: indexOf;
		if (_src[pos] != '$' || pos + 1 >= _src.length)
			return pos;
		const c = _src[pos + 1];
		if (c == '(')
			return skipParenthesis(pos + 2);
		if (c == '{')
			return skipBrace(pos + 2, inDoubleQuote);
		if (_bash && c == '[')
			return skipBracket(pos + 2);
		// $${ の { などを展開の始まりと誤らないため、特殊な変数は2文字をまとめて扱う
		return "$!?@*#-0123456789".indexOf(c) >= 0 ? pos + 2 : pos;
	}
	
	// 引用符・エスケープ・展開のいずれか1つを読み飛ばす。該当しなければ pos を返す
	size_t skipUnit(size_t pos, bool inDoubleQuote) pure @safe
	{
		switch (_src[pos])
		{
		case '\\':
			return pos + 2 > _src.length ? unclosed : pos + 2;
		case '"':
			return skipDoubleQuoted(pos + 1);
		case '`':
			return skipQuoted(pos + 1, '`', true);
		case '\'':
			// "${...}" の中の ' を引用符とみなすのは、bash だけ
			return inDoubleQuote && !_bash ? pos : skipQuoted(pos + 1, '\'', false);
		default:
			if (_bash && !inDoubleQuote && _src[pos .. $].startsWith("$'"))
				return skipQuoted(pos + 2, '\'', true);
			return skipExpansion(pos, inDoubleQuote);
		}
	}
	
	size_t skipParenthesis(size_t pos) pure @safe
	{
		import std.string: indexOf;
		size_t depth = 1;
		bool startsWord = true;
		while (pos < _src.length)
		{
			const next = skipUnit(pos, false);
			if (next == unclosed)
				return unclosed;
			if (next != pos)
			{
				pos = next;
				startsWord = false;
				continue;
			}
			const c = _src[pos];
			if (c == '#' && startsWord)
			{
				while (pos < _src.length && _src[pos] != '\n')
					pos++;
				continue;
			}
			startsWord = " \t\n;|&(".indexOf(c) >= 0;
			pos++;
			if (c == '(')
			{
				depth++;
			}
			else if (c == ')' && --depth == 0)
			{
				return pos;
			}
			else
			{
				// 何もしない
			}
		}
		return unclosed;
	}
	
	size_t skipBrace(size_t pos, bool inDoubleQuote) pure @safe
	{
		while (pos < _src.length)
		{
			const next = skipUnit(pos, inDoubleQuote);
			if (next == unclosed)
				return unclosed;
			if (next == pos && _src[pos] == '}')
				return pos + 1;
			pos = next == pos ? pos + 1 : next;
		}
		return unclosed;
	}
	
	size_t skipBracket(size_t pos) pure @safe
	{
		size_t depth = 1;
		while (pos < _src.length)
		{
			const next = skipUnit(pos, false);
			if (next == unclosed)
				return unclosed;
			if (next == pos && _src[pos] == '[')
				depth++;
			if (next == pos && _src[pos] == ']' && --depth == 0)
				return pos + 1;
			pos = next == pos ? pos + 1 : next;
		}
		return unclosed;
	}
	
	// 展開の構文を、元の文字のまま引数に加える
	void appendRaw(size_t end) pure @safe
	{
		begin();
		if (end == unclosed)
		{
			_cur ~= _src[_pos .. $];
			fail("Unclosed expansion in command line");
		}
		_cur ~= _src[_pos .. end];
		_pos = end;
	}
	
	void parseSingleQuoted() pure @safe
	{
		begin();
		const end = skipQuoted(_pos + 1, '\'', false);
		if (end == unclosed)
		{
			_cur ~= _src[_pos + 1 .. $];
			fail("Unclosed `'` in command line");
		}
		_cur ~= _src[_pos + 1 .. end - 1];
		_pos = end;
	}
	
	void parseDoubleQuoted() pure @safe
	{
		import std.string: indexOf;
		begin();
		_pos++;
		while (_pos < _src.length)
		{
			const c = _src[_pos];
			if (c == '"')
			{
				_pos++;
				return;
			}
			if (c == '\\')
			{
				if (_pos + 1 >= _src.length)
				{
					_cur ~= c;
					break;
				}
				const next = _src[_pos + 1];
				_pos += 2;
				if (next == '\n')
					continue;
				if ("$`\"\\".indexOf(next) < 0)
					_cur ~= c;
				_cur ~= next;
				continue;
			}
			const end = c == '`' ? skipQuoted(_pos + 1, '`', true) : skipExpansion(_pos, true);
			if (end != _pos)
			{
				appendRaw(end);
			}
			else
			{
				_cur ~= c;
				_pos++;
			}
		}
		fail("Unclosed `\"` in command line");
	}
	
	// 基数 radix の数字を最大 maxCnt 桁読む。桁があふれた分は、bash と同じく上位から失われる
	uint parseDigits(uint radix, size_t maxCnt, out size_t cnt) pure @safe
	{
		uint ret;
		for (; cnt < maxCnt && _pos < _src.length; cnt++, _pos++)
		{
			const c = _src[_pos];
			const lower = c | 0x20;
			uint digit = uint.max;
			if (c >= '0' && c <= '9')
			{
				digit = c - '0';
			}
			else if (lower >= 'a' && lower <= 'f')
			{
				digit = lower - 'a' + 10;
			}
			else
			{
				// 何もしない
			}
			if (digit >= radix)
				break;
			ret = ret * radix + digit;
		}
		return ret;
	}
	
	// bash はサロゲートなども変換するため、std.utf.encode は使えない
	static string encodeUtf8(uint v) pure nothrow @safe
	{
		if (v < 0x80)
			return [cast(immutable char)v];
		immutable(char)[] ret;
		int shift;
		if (v < 0x800)
		{
			ret ~= cast(char)(0xC0 | v >> 6);
		}
		else if (v < 0x10000)
		{
			ret ~= cast(char)(0xE0 | v >> 12);
			shift = 6;
		}
		else
		{
			ret ~= cast(char)(0xF0 | v >> 18);
			shift = 12;
		}
		for (; shift >= 0; shift -= 6)
			ret ~= cast(char)(0x80 | (v >> shift & 0x3F));
		return ret;
	}
	
	// $'...' の \ の次から、エスケープ1つを解釈する。値が 0 になる場合は null を返す
	string parseAnsiEscape() pure @safe
	{
		import std.string: indexOf;
		static string fromByte(uint v)
		{
			return (v & 0xFF) == 0 ? null : [cast(immutable char)(v & 0xFF)];
		}
		const start = _pos;
		const c = _src[_pos];
		const idx = `abeEfnrtv\'"?`.indexOf(c);
		if (idx >= 0)
		{
			_pos++;
			return "\a\b\x1B\x1B\f\n\r\t\v\\'\"?"[idx .. idx + 1];
		}
		size_t cnt;
		if (c >= '0' && c <= '7')
			return fromByte(parseDigits(8, 3, cnt));
		_pos++;
		if (c == 'x')
		{
			const braced = _pos < _src.length && _src[_pos] == '{';
			if (braced)
				_pos++;
			const v = parseDigits(16, braced ? size_t.max : 2, cnt);
			if (braced && _pos < _src.length && _src[_pos] == '}')
				_pos++;
			return cnt == 0 && !braced ? `\x` : fromByte(v);
		}
		if (c == 'u' || c == 'U')
		{
			const v = parseDigits(16, c == 'u' ? 4 : 8, cnt);
			if (cnt == 0)
				return _src[start - 1 .. _pos];
			return v == 0 ? null : encodeUtf8(v);
		}
		if (c == 'c' && _pos < _src.length && _src[_pos] != '\'')
		{
			const d = _src[_pos++];
			if (d == '\\' && _pos < _src.length && _src[_pos] == '\\')
				_pos++;
			return fromByte(d == '?' ? 0x7F : d & 0x1F);
		}
		return _src[start - 1 .. _pos];
	}
	
	void parseAnsiQuoted() pure @safe
	{
		begin();
		_pos += 2;
		// bash では、値が 0 の文字に達すると、閉じる ' までの残りが捨てられる
		bool truncated;
		while (_pos < _src.length)
		{
			const c = _src[_pos++];
			if (c == '\'')
				return;
			string val = _src[_pos - 1 .. _pos];
			if (c == '\\' && _pos < _src.length)
				val = parseAnsiEscape();
			if (val is null)
				truncated = true;
			if (!truncated)
				_cur ~= val;
		}
		fail("Unclosed `$'` in command line");
	}
	
	// 直後が < か > のとき、引数ではなくリダイレクトの番号になるか
	bool isDescriptor() pure @safe
	{
		import std.ascii: isAlpha, isAlphaNum, isDigit;
		if (!_exists || !_plain)
			return false;
		if (!_bash)
			return _cur.length == 1 && isDigit(_cur[0]);
		if (_cur.representation.all!isDigit)
			return true;
		return _cur.length > 2 && _cur[0] == '{' && _cur[$ - 1] == '}'
			&& (isAlpha(_cur[1]) || _cur[1] == '_')
			&& _cur[1 .. $ - 1].representation.all!(a => isAlphaNum(a) || a == '_');
	}
	
	void parseLineBreak() pure @safe
	{
		static bool isSpace(char c)
		{
			return _isBlank(c) || c == '\n';
		}
		flush();
		if (_args.length != 0 && !_src[_pos .. $].representation.all!(a => isSpace(a)))
			fail("Unexpected line break in command line");
		_pos++;
	}
	
	void parseBackslash() pure @safe
	{
		if (_pos + 1 >= _src.length)
		{
			_cur ~= '\\';
			_exists = true;
		}
		else if (_src[_pos + 1] != '\n')
		{
			begin();
			_cur ~= _src[_pos + 1];
		}
		else
		{
			// 何もしない。\ と改行は、行の継続として取り除く
		}
		_pos += 2;
	}
	
	void parseOther() pure @safe
	{
		import std.string: indexOf;
		const c = _src[_pos];
		const end = c == '`' ? skipQuoted(_pos + 1, '`', true) : skipExpansion(_pos, false);
		if (end != _pos)
		{
			appendRaw(end);
			return;
		}
		if (c == '#' && !_exists)
			fail("Unexpected comment in command line");
		if ("<>&|;()".indexOf(c) >= 0)
		{
			if ((c == '<' || c == '>') && isDescriptor())
			{
				_cur = null;
				_exists = false;
			}
			fail("Unexpected operator `" ~ c ~ "` in command line");
		}
		_cur ~= c;
		_exists = true;
		_pos++;
	}
	
public:
	this(string src, bool bash) pure nothrow @nogc @safe
	{
		_src = src;
		_bash = bash;
	}
	
	string[] parse() pure @safe
	{
		while (_pos < _src.length)
		{
			switch (_src[_pos])
			{
			case ' ', '\t':
				flush();
				_pos++;
				break;
			case '\n':
				parseLineBreak();
				break;
			case '\\':
				parseBackslash();
				break;
			case '\'':
				parseSingleQuoted();
				break;
			case '"':
				parseDoubleQuoted();
				break;
			default:
				if (_bash && _src[_pos .. $].startsWith("$'"))
				{
					parseAnsiQuoted();
				}
				else if (_bash && _src[_pos .. $].startsWith("$\""))
				{
					fail("Unsupported `$\"` in command line");
				}
				else
				{
					parseOther();
				}
				break;
			}
		}
		flush();
		return _args;
	}
}

/*******************************************************************************
 * sh の規則で、コマンドラインを引数に分割する
 *
 * dash の動作に合わせる。
 * 変数(`$VAR`)、コマンド置換(`$(...)`)、グロブ(`*`)などは展開せず、元の文字のまま残す。
 * シェルが解析した引数と、起動したプログラムの `argv` に渡る引数は、常に同じになる。
 *
 * Params:
 *      args = コマンドライン。先頭はプログラム名とみなす
 * Returns:
 *      プログラム名を先頭とする引数の配列
 * Throws:
 *      次の場合、`CommandLineParseException` を投げる
 *      - 引用符の外に、演算子 (`&` `|` `;` `<` `>` `(` `)`)、コメント、コマンドを区切る改行がある
 *      - 引用符や `$(...)` などが閉じていない
 */
string[] parseCommandLineArgumentsShell(string args) pure @safe
{
	return PosixCommandLineParser(args, false).parse();
}

///
@safe unittest
{
	import std.exception: collectException;
	assert(parseCommandLineArgumentsShell(`prog 'a b' "c $D" e\ f *.txt`)
		== ["prog", "a b", "c $D", "e f", "*.txt"]);
	
	// 失敗した場合は、その位置までの引数を例外から取得できる
	auto e = collectException!CommandLineParseException(parseCommandLineArgumentsShell("prog a | b"));
	assert(e.args == ["prog", "a"]);
}

/*******************************************************************************
 * bash の規則で、コマンドラインを引数に分割する
 *
 * `parseCommandLineArgumentsShell` との主な違いは、`$'...'` に対応し、改行などを記述できること。
 * 変数(`$VAR`)、コマンド置換(`$(...)`)、グロブ(`*`)、ブレース展開(`{a,b}`)などは展開せず、
 * 元の文字のまま残す。
 * シェルが解析した引数と、起動したプログラムの `argv` に渡る引数は、常に同じになる。
 *
 * `parseCommandLineArgumentsPosix` と `parseCommandLineArguments` はこの関数の別名であり、
 * 実行中のプラットフォームによらず、bash の規則で分割する。
 *
 * Limitations:
 *      次の構文には対応せず、例外を投げる。
 *      - ヒアストリング(`<<<`)、ヒアドキュメント(`<<`)
 *      - プロセス置換(`<(...)`、`>(...)`)
 *      - ロケールによる翻訳(`$"..."`)
 * Params:
 *      args = コマンドライン。先頭はプログラム名とみなす
 * Returns:
 *      プログラム名を先頭とする引数の配列
 * Throws:
 *      次の場合、`CommandLineParseException` を投げる
 *      - 引用符の外に、演算子 (`&` `|` `;` `<` `>` `(` `)`)、コメント、コマンドを区切る改行がある
 *      - 引用符や `$(...)` などが閉じていない
 *      - 対応していない構文がある
 */
string[] parseCommandLineArgumentsBash(string args) pure @safe
{
	return PosixCommandLineParser(args, true).parse();
}

/// ditto
alias parseCommandLineArgumentsPosix = parseCommandLineArgumentsBash;

/// ditto
alias parseCommandLineArguments = parseCommandLineArgumentsPosix;

///
@safe unittest
{
	assert(parseCommandLineArguments(`prog 'a b' $'c\nd' {e,f}`) == ["prog", "a b", "c\nd", "{e,f}"]);
}

private bool _isPsSingleQuote(dchar c) pure nothrow @nogc @safe
{
	return c == '\'' || (c >= '\u2018' && c <= '\u201B');
}

private bool _isPsDoubleQuote(dchar c) pure nothrow @nogc @safe
{
	return c == '"' || (c >= '\u201C' && c <= '\u201E');
}

/*******************************************************************************
 * PowerShell の構文解析で得た、引数1つ分の情報
 */
private struct PowershellArgument
{
	// 配列の要素。配列でない引数では1つだけになる
	string[] values;
	// `-名前:値` の `-名前:` の部分
	string   parameter;
	// `-名前:` と値の間に空白があるか
	bool     separated;
	// values[i] と values[i + 1] の間の , の前に空白があるか
	bool[]   blankBefore;
	// values[i] と values[i + 1] の間の , の後ろに空白があるか
	bool[]   blankAfter;
	// 配列全体の、入力での文字列
	string   source;
}

/*******************************************************************************
 * PowerShell のコマンドラインの構文解析
 */
private struct PowershellCommandLineParser
{
private:
	enum size_t unclosed = size_t.max;
	
	string _src;
	bool   _core;                // PowerShell 7 の規則にするか
	size_t _pos;
	
	PowershellArgument[] _args;
	PowershellArgument   _arg;  // 解析中の引数
	size_t _srcStart;            // 解析中の引数の、最初の要素の開始位置
	size_t _srcEnd;              // 解析中の引数の、最後の要素の終了位置
	size_t _parameterEnd;        // `-名前:` の終了位置
	size_t _commaPos;            // 最後に読んだ配列の区切りの位置
	bool   _awaitsElement;       // 配列の区切りの次の要素を待っている
	bool   _parametersEnded;     // `--` より後ろでは、`-名前` はパラメーターにならない
	
	string _cur;                 // 解析中の要素
	size_t _curStart;
	bool   _exists;              // 引用符だけの空の要素を、要素がない状態と区別する
	bool   _atHead = true;       // 要素の先頭にいる。先頭から始まる引用符だけが、閉じた位置で要素を終える
	bool   _closed;              // 要素の先頭から始まった引用符か $(...) が閉じた
	bool   _inParameter;         // `-名前` の途中
	
	dchar peek(size_t pos, out size_t next) pure @safe
	{
		next = pos;
		return _decodeAt(_src, next);
	}
	
	// pos に文字がなければ、どの判定にも該当しない文字を返す
	dchar peek(size_t pos) pure @safe
	{
		size_t next;
		return pos < _src.length ? peek(pos, next) : dchar.init;
	}
	
	static bool isLineBreak(dchar c) pure nothrow @nogc @safe
	{
		return c == '\n' || c == '\r';
	}
	
	static bool isDash(dchar c) pure nothrow @nogc @safe
	{
		return c == '-' || (c >= '\u2013' && c <= '\u2015');
	}
	
	static bool isNameStart(dchar c) pure nothrow @nogc @safe
	{
		import std.uni: isAlpha;
		return isAlpha(c) || c == '_' || c == '?';
	}
	
	// CR と LF の組を1つの改行とみなして、改行の次の位置を返す
	size_t skipLineBreak(size_t pos) pure @safe
	{
		return _src[pos .. $].startsWith("\r\n") ? pos + 2 : pos + 1;
	}
	
	// 空白と、` で継続した改行を読み飛ばす
	size_t skipSpaces(size_t pos, bool skipsLineBreak) pure @safe
	{
		while (pos < _src.length)
		{
			size_t next;
			const c = peek(pos, next);
			if (_isWideBlank(c) || (skipsLineBreak && isLineBreak(c)))
			{
				pos = next;
			}
			else if (c == '`' && isLineBreak(peek(next)))
			{
				pos = skipLineBreak(next);
			}
			else if (c == '`' && _isWideBlank(peek(next)))
			{
				peek(next, pos);
			}
			else
			{
				break;
			}
		}
		return pos;
	}
	
	void append(string val) pure @safe
	{
		_cur ~= val;
		_exists = true;
		_atHead = false;
	}
	
	void appendUntil(size_t end) pure @safe
	{
		append(_src[_pos .. end]);
		_pos = end;
	}
	
	// 解析中の要素を、引数に加える
	void finishElement() pure @safe
	{
		if (_exists)
		{
			if (_arg.values.length != 0)
			{
				_arg.blankBefore ~= _commaPos != _srcEnd;
				_arg.blankAfter ~= _curStart != _commaPos + 1;
			}
			else
			{
				_srcStart = _curStart;
				_arg.separated = _arg.parameter.length != 0 && _curStart != _parameterEnd;
			}
			_arg.values ~= _cur;
			_srcEnd = _pos;
			_awaitsElement = false;
		}
		_cur = null;
		_exists = false;
		_atHead = true;
		_closed = false;
		_inParameter = false;
	}
	
	void finishArgument() pure @safe
	{
		finishElement();
		if (_arg.values.length != 0)
			_arg.source = _src[_srcStart .. _srcEnd];
		if (_arg.values.length != 0 || _arg.parameter.length != 0)
			_args ~= _arg;
		_arg = PowershellArgument.init;
		_awaitsElement = false;
	}
	
	// 要素を終える。次に , があれば配列が続き、なければ引数も終わる
	void finish() pure @safe
	{
		const isPlainArgument = _arg.parameter.length == 0 && !_awaitsElement;
		const isParameter = _inParameter && isPlainArgument;
		if (_args.length != 0 && isPlainArgument && isDoubleDash(_src[_curStart .. _pos]))
			_parametersEnded = true;
		finishElement();
		if (_args.length != 0)
		{
			const next = skipSpaces(_pos, false);
			if (next < _src.length && _src[next] == ',')
			{
				if (isParameter)
					fail("Unexpected `,` after parameter in command line");
				_commaPos = next;
				_pos = skipSpaces(next + 1, true);
				_curStart = _pos;
				_awaitsElement = true;
				return;
			}
		}
		finishArgument();
	}
	
	static bool isDoubleDash(string val) pure @safe
	{
		size_t pos;
		foreach (i; 0 .. 2)
		{
			if (pos >= val.length || !isDash(_decodeAt(val, pos)))
				return false;
		}
		return pos == val.length;
	}
	
	noreturn fail(string msg) pure @safe
	{
		finishArgument();
		throw new CommandLineParseException(msg, null);
	}
	
	noreturn failByOperator(dchar c) pure @safe
	{
		import std.conv: to;
		fail("Unexpected operator `" ~ c.to!string ~ "` in command line");
	}
	
	// `-名前:` の値か、配列の2番目以降の要素を解析しているか
	bool inValue() pure nothrow @nogc @safe
	{
		return _arg.parameter.length != 0 || _awaitsElement || _parametersEnded;
	}
	
	// _pos が ` の次にあるとき、エスケープ1つを解釈する
	void parseEscape() pure @safe
	{
		import std.string: indexOf;
		size_t next;
		const c = peek(_pos, next);
		const idx = "0abfnrtv".indexOf(c);
		if (idx >= 0)
		{
			append("\0\a\b\f\n\r\t\v"[idx .. idx + 1]);
			_pos = next;
		}
		else if (_core && c == 'e')
		{
			append("\x1B");
			_pos = next;
		}
		else if (_core && c == 'u')
		{
			_pos = next;
			parseUnicodeEscape();
		}
		else
		{
			appendUntil(next);
		}
	}
	
	// `u の次から、{16進数} を解釈する
	void parseUnicodeEscape() pure @safe
	{
		import std.ascii: isHexDigit;
		import std.conv: to;
		import std.utf: isValidDchar;
		if (peek(_pos) == '{')
		{
			const start = _pos + 1;
			size_t end = start;
			while (end < _src.length && isHexDigit(_src[end]))
				end++;
			if (end > start && end - start <= 6 && peek(end) == '}')
			{
				const c = cast(dchar)_src[start .. end].to!uint(16);
				if (isValidDchar(c))
				{
					append(c.to!string);
					_pos = end + 1;
					return;
				}
			}
		}
		fail("Invalid Unicode escape sequence in command line");
	}
	
	size_t skipVariableBrace(size_t pos) pure nothrow @nogc @safe
	{
		for (; pos < _src.length; pos++)
		{
			if (_src[pos] == '`')
			{
				pos++;
			}
			else if (_src[pos] == '}')
			{
				return pos + 1;
			}
			else
			{
				// 何もしない
			}
		}
		return unclosed;
	}
	
	// "..." の中の $(...) では、引用符を考慮せずに ( と ) の対応だけで終わりが決まる
	size_t skipParenthesisInString(size_t pos) pure nothrow @nogc @safe
	{
		size_t depth = 1;
		for (; pos < _src.length; pos++)
		{
			if (_src[pos] == '`')
			{
				pos++;
			}
			else if (_src[pos] == '(')
			{
				depth++;
			}
			else if (_src[pos] == ')' && --depth == 0)
			{
				return pos + 1;
			}
			else
			{
				// 何もしない
			}
		}
		return unclosed;
	}
	
	size_t skipString(size_t pos, bool isDouble) pure @safe
	{
		while (pos < _src.length)
		{
			size_t next;
			const c = peek(pos, next);
			if (isDouble ? _isPsDoubleQuote(c) : _isPsSingleQuote(c))
				return next;
			if (isDouble && c == '`')
			{
				next++;
			}
			else if (isDouble && c == '$' && peek(next) == '(')
			{
				next = skipParenthesisInString(next + 1);
				if (next == unclosed)
					return unclosed;
			}
			else
			{
				// 何もしない
			}
			pos = next;
		}
		return unclosed;
	}
	
	size_t skipParenthesis(size_t pos) pure @safe
	{
		size_t depth = 1;
		while (pos < _src.length)
		{
			size_t next;
			const c = peek(pos, next);
			if (_isPsSingleQuote(c) || _isPsDoubleQuote(c))
			{
				next = skipString(next, _isPsDoubleQuote(c));
				if (next == unclosed)
					return unclosed;
			}
			else if (c == '`')
			{
				next++;
			}
			else if (c == '(')
			{
				depth++;
			}
			else if (c == ')' && --depth == 0)
			{
				return next;
			}
			else
			{
				// 何もしない
			}
			pos = next;
		}
		return unclosed;
	}
	
	// 展開の構文を、元の文字のまま要素に加える
	void appendRaw(size_t end) pure @safe
	{
		if (end == unclosed || end > _src.length)
		{
			appendUntil(_src.length);
			fail("Unclosed expansion in command line");
		}
		appendUntil(end);
	}
	
	void parseString(bool isDouble) pure @safe
	{
		size_t next;
		peek(_pos, next);
		_pos = next;
		_exists = true;
		while (_pos < _src.length)
		{
			const c = peek(_pos, next);
			if (isDouble ? _isPsDoubleQuote(c) : _isPsSingleQuote(c))
			{
				_pos = next;
				const doubled = peek(_pos);
				if (isDouble ? _isPsDoubleQuote(doubled) : _isPsSingleQuote(doubled))
				{
					// 引用符を2つ続けると、2つ目の引用符が文字になる
					peek(_pos, next);
					appendUntil(next);
					continue;
				}
				_atHead = false;
				return;
			}
			if (isDouble && c == '`')
			{
				_pos = next;
				if (_pos >= _src.length)
					break;
				parseEscape();
			}
			else if (isDouble && c == '$' && peek(next) == '(')
			{
				appendRaw(skipParenthesisInString(next + 1));
			}
			else if (isDouble && c == '$' && peek(next) == '{')
			{
				appendRaw(skipVariableBrace(next + 1));
			}
			else
			{
				appendUntil(next);
			}
		}
		fail("Unclosed quotation mark in command line");
	}
	
	// _pos が @' か @" にあるとき、ヒア文字列を解釈する
	void parseHereString() pure @safe
	{
		size_t start;
		const isDouble = _isPsDoubleQuote(peek(_pos + 1, start));
		while (start < _src.length && _isWideBlank(_src[start]))
			start++;
		if (!isLineBreak(peek(start)) || (_src[start] == '\r' && !_src[start .. $].startsWith("\r\n")))
			fail("Unexpected character after here-string header in command line");
		start = skipLineBreak(start);
		_exists = true;
		_atHead = false;
		for (size_t line = start; ; )
		{
			size_t next;
			const c = line < _src.length ? peek(line, next) : dchar.init;
			if ((isDouble ? _isPsDoubleQuote(c) : _isPsSingleQuote(c)) && peek(next) == '@')
			{
				// 終わりの記号の直前の改行は、値に含まれない
				size_t end = max(start, line - 1);
				if (end > start && _src[end - 1] == '\r')
					end--;
				appendHereString(_src[start .. end], isDouble);
				_pos = next + 1;
				return;
			}
			while (line < _src.length && _src[line] != '\n')
				line++;
			if (line >= _src.length)
			{
				appendHereString(_src[start .. $], isDouble);
				_pos = _src.length;
				fail("Unclosed here-string in command line");
			}
			line++;
		}
	}
	
	void appendHereString(string content, bool isDouble) pure @safe
	{
		if (!isDouble)
		{
			_cur ~= content;
			return;
		}
		auto sub = PowershellCommandLineParser(content, _core);
		while (sub._pos < content.length)
		{
			const isEscape = content[sub._pos] == '`' && sub._pos + 1 < content.length;
			sub._pos++;
			if (isEscape)
			{
				const parsed = sub._cur;
				try
				{
					sub.parseEscape();
				}
				catch (CommandLineParseException e)
				{
					_cur ~= parsed;
					fail(e.msg);
				}
			}
			else
			{
				sub._cur ~= content[sub._pos - 1];
			}
		}
		_cur ~= sub._cur;
	}
	
	// 1つの引数だけで、値が --% か
	bool isStopParsingToken() pure nothrow @nogc @safe
	{
		return _exists && _cur == "--%" && !_closed && isFirstOfArgument();
	}
	
	bool isFirstOfArgument() pure nothrow @nogc @safe
	{
		return _args.length != 0 && _arg.values.length == 0 && _arg.parameter.length == 0;
	}
	
	// --% より後ろの文字列を、解釈せずに1つの引数にする
	void parseVerbatim() pure @safe
	{
		if (!_exists)
			append("--%");
		finishArgument();
		_pos = skipWideBlanks(_pos);
		_curStart = _pos;
		bool quoted;
		size_t end = _pos;
		for (; end < _src.length && !isLineBreak(_src[end]); end++)
		{
			if (_src[end] == '"')
				quoted = !quoted;
			if (!quoted && (_src[end] == '|' || _src[end .. $].startsWith("&&")))
				break;
		}
		appendUntil(end);
		finishArgument();
	}
	
	size_t skipWideBlanks(size_t pos) pure @safe
	{
		while (_isWideBlank(peek(pos)))
			peek(pos, pos);
		return pos;
	}
	
	// 要素の先頭だけで特別な意味を持つ字句を解析する。該当しなければ false を返す
	bool parseHead(dchar c, size_t next) pure @safe
	{
		import std.uni: isAlpha;
		import std.string: indexOf;
		const following = peek(next);
		if (c == '#')
			fail("Unexpected comment in command line");
		if (c == '<' || c == '>')
			failByOperator(c);
		if (following == '>' && ((c >= '1' && c <= '6') || c == '*'))
			failByOperator('>');
		if (_src[_pos .. $].startsWith("--%") && isFirstOfArgument())
		{
			const end = peek(_pos + 3);
			if (_pos + 3 >= _src.length || _isWideBlank(end) || "\n\r,;(){}&|".indexOf(end) >= 0)
			{
				_pos += 3;
				parseVerbatim();
				return true;
			}
		}
		if (c == ']')
		{
			appendUntil(next);
			finish();
			return true;
		}
		if (c == '.')
		{
			const afterDollar = following == '$' ? peek(next + 1) : dchar.init;
			if (following == '\'' || following == '"'
			 || (following == '$' && ("({_$^?".indexOf(afterDollar) >= 0 || isAlpha(afterDollar))))
			{
				appendUntil(next);
				finish();
				return true;
			}
		}
		if (c == '`' && _isWideBlank(following))
		{
			peek(next, _pos);
			return true;
		}
		if (_core && c == '$')
		{
			const end = skipVariableName(next);
			if (end > next && peek(end) == '=')
			{
				// 単純な変数の直後の = は、PowerShell 7 では次の引数になる
				appendUntil(end);
				finish();
				_curStart = _pos;
				appendUntil(_pos + 1);
				return true;
			}
		}
		if (_args.length != 0 && isDash(c) && isNameStart(following))
		{
			_inParameter = true;
			appendUntil(next);
			return true;
		}
		return false;
	}
	
	size_t skipVariableName(size_t pos) pure @safe
	{
		import std.ascii: isDigit;
		const start = pos;
		while (pos < _src.length)
		{
			size_t next;
			const c = peek(pos, next);
			const isScope = c == ':' && pos > start && next < _src.length && _src[next] != ':';
			if (!isNameStart(c) && !isDigit(c) && !isScope)
				break;
			pos = next;
		}
		return pos;
	}
	
	// `-名前` の途中の文字を解析する。通常の引数として扱う場合は false を返す
	bool parseParameter(dchar c, size_t next) pure @safe
	{
		if (c == '.' || c == '[')
		{
			finish();
		}
		else if (c == ':')
		{
			_inParameter = false;
			if (inValue())
			{
				appendUntil(next);
				_closed = true;
			}
			else
			{
				_arg.parameter = _cur ~ ":";
				_cur = null;
				_exists = false;
				_atHead = true;
				_pos = next;
				_parameterEnd = next;
			}
		}
		else if (_isPsSingleQuote(c) || _isPsDoubleQuote(c))
		{
			_inParameter = false;
			return false;
		}
		else
		{
			appendUntil(next);
		}
		return true;
	}
	
	void parseBacktick(size_t next) pure @safe
	{
		if (next >= _src.length)
		{
			if (!_exists)
				fail("Incomplete escape sequence in command line");
			appendUntil(next);
		}
		else if (!_exists && isLineBreak(_src[next]))
		{
			_pos = skipLineBreak(next);
		}
		else
		{
			_pos = next;
			parseEscape();
		}
	}
	
	void parseOther(dchar c, size_t next) pure @safe
	{
		import std.string: indexOf;
		const following = peek(next);
		const wasHead = _atHead;
		if ("&|;(){}".indexOf(c) >= 0)
			failByOperator(c);
		if (_inParameter && parseParameter(c, next))
			return;
		if (_isPsSingleQuote(c) || _isPsDoubleQuote(c))
		{
			parseString(_isPsDoubleQuote(c));
			_closed = wasHead;
		}
		else if (c == '`')
		{
			parseBacktick(next);
		}
		else if (c == '$' && following == '(')
		{
			appendRaw(skipParenthesis(next + 1));
			_closed = wasHead;
		}
		else if (c == '$' && following == '{')
		{
			appendRaw(skipVariableBrace(next + 1));
		}
		else if (c == '@' && wasHead && (_isPsSingleQuote(following) || _isPsDoubleQuote(following)))
		{
			parseHereString();
			_closed = true;
		}
		else if (c == '@' && !_exists && (following == '(' || following == '{'))
		{
			failByOperator(c);
		}
		else
		{
			appendUntil(next);
		}
	}
	
	void checkMissingValue() pure @safe
	{
		if (!_exists && (_awaitsElement || _arg.parameter.length != 0))
			fail("Missing argument in command line");
	}
	
	// 先頭の空白と改行、呼び出し演算子 & を読み飛ばす
	void parseBeginning() pure @safe
	{
		_pos = skipSpaces(_pos, true);
		if (peek(_pos) == '&' && peek(_pos + 1) != '&')
			_pos++;
	}
	
public:
	this(string src, bool core) pure nothrow @nogc @safe
	{
		_src = src;
		_core = core;
	}
	
	// 失敗した場合も、それまでの引数を args から取得できる
	void parse() pure @safe
	{
		import std.string: indexOf;
		parseBeginning();
		while (_pos < _src.length)
		{
			if (!_exists)
				_curStart = _pos;
			size_t next;
			const c = peek(_pos, next);
			if (isStopParsingToken() && (_isWideBlank(c) || "\n\r,;(){}&|".indexOf(c) >= 0))
			{
				parseVerbatim();
			}
			else if (isLineBreak(c))
			{
				checkMissingValue();
				finishArgument();
				_pos = skipSpaces(_pos, true);
				if (_pos < _src.length)
					fail("Unexpected line break in command line");
			}
			else if (_isWideBlank(c))
			{
				if (_exists)
				{
					finish();
				}
				else
				{
					_pos = next;
				}
			}
			else if (_closed)
			{
				finish();
			}
			else if (c == ',' && _args.length != 0)
			{
				if (!_exists)
					fail("Unexpected `,` in command line");
				finish();
			}
			else if (_exists || !parseHead(c, next))
			{
				parseOther(c, next);
			}
			else
			{
				// 何もしない。parseHead で解析した
			}
		}
		if (isStopParsingToken())
			parseVerbatim();
		checkMissingValue();
		finishArgument();
	}
	
	const(PowershellArgument)[] args() const pure nothrow @nogc @safe
	{
		return _args;
	}
}

// 構文解析の結果を、PowerShell が解釈した引数にする
private string[] _toPowershellValues(const(PowershellArgument)[] args) pure @safe
{
	string[] ret;
	foreach (ref arg; args)
	{
		string cur = arg.parameter;
		if (arg.separated)
		{
			ret ~= cur;
			cur = null;
		}
		foreach (i, val; arg.values)
		{
			if (i != 0)
			{
				// 配列であることは表せないため、区切りの , を文字として残す
				if (arg.blankBefore[i - 1])
				{
					ret ~= cur;
					cur = null;
				}
				cur ~= ",";
				if (arg.blankAfter[i - 1])
				{
					ret ~= cur;
					cur = null;
				}
			}
			cur ~= val;
		}
		if (arg.values.length != 0 || !arg.separated)
			ret ~= cur;
	}
	return ret;
}

private bool _hasUnquotedSpace(string val, bool ignoresEscapedQuote) pure @safe
{
	bool quoted;
	bool escaped;
	for (size_t pos; pos < val.length; )
	{
		const c = _decodeAt(val, pos);
		if (c == '"' && !escaped)
		{
			quoted = !quoted;
		}
		else if (!quoted && (_isWideBlank(c) || c == '\n' || c == '\r'))
		{
			return true;
		}
		else
		{
			// 何もしない
		}
		escaped = ignoresEscapedQuote && c == '\\';
	}
	return false;
}

/*******************************************************************************
 * Windows PowerShell 5.1 が exe を起動するときのコマンドラインを組み立てて、分割する
 * 
 * 値の中の `"` をエスケープしないなど、値がそのままでは届かない組み立て方を再現する。
 */
private string[] _toWindowsPowershellArgv(string name, const(PowershellArgument)[] args) pure @safe
{
	bool verbatim;
	string line;
	foreach (ref arg; args)
	{
		line ~= " " ~ arg.parameter;
		if (arg.separated)
			line ~= " ";
		if (arg.values.length == 1 && arg.values[0] == "--%")
		{
			verbatim = true;
			continue;
		}
		const isSingle = !arg.blankBefore.canFind(true) && !arg.blankAfter.canFind(true);
		bool written;
		foreach (val; arg.values)
		{
			if (val.length == 0)
				continue;
			if (written)
				line ~= isSingle ? "," : " ";
			written = true;
			line ~= !verbatim && _hasUnquotedSpace(val, false) ? `"` ~ val ~ `"` : val;
		}
	}
	return name ~ _splitWindowsArguments(line, true);
}

/*******************************************************************************
 * PowerShell 7 が、既定の設定で exe を起動するときの引数を求める
 */
private string[] _toPowershellCoreArgv(string name, const(PowershellArgument)[] args) pure @safe
{
	static auto splitBySpace(string val)
	{
		return val.splitter(' ').filter!(a => a.length != 0);
	}
	
	bool verbatim;
	string[] ret = [name];
	foreach (ref arg; args)
	{
		void put(string val)
		{
			// 値が `-名前:` と同じ場合は、どちらも渡されない
			if (arg.parameter.length != 0 && val == arg.parameter)
				return;
			if (arg.separated)
			{
				ret ~= arg.parameter;
				ret ~= val;
			}
			else
			{
				ret ~= arg.parameter ~ val;
			}
		}
		if (arg.values.length == 0)
		{
			ret ~= arg.parameter;
			continue;
		}
		if (arg.values.length == 1 && arg.values[0] == "--%")
		{
			verbatim = true;
			continue;
		}
		foreach (val; arg.values)
		{
			if (val.length == 0)
			{
				put(val);
			}
			else if (verbatim)
			{
				ret ~= splitBySpace(val).array;
			}
			else if (arg.values.length == 1 || _hasUnquotedSpace(val, true))
			{
				put(val);
			}
			else
			{
				// 空白を含まない要素に達すると、配列全体の入力の文字列が、引用符も含めて空白で分割される
				splitBySpace(arg.source).each!put;
				break;
			}
		}
	}
	return ret;
}

private string[] _parsePowershell(string args, CommandLineParseTarget target, bool core) pure @safe
{
	string[] convert(const(PowershellArgument)[] parsed)
	{
		if (target == CommandLineParseTarget.shell || parsed.length == 0)
			return _toPowershellValues(parsed);
		const name = _toPowershellValues(parsed[0 .. 1])[0];
		return core
			? _toPowershellCoreArgv(name, parsed[1 .. $])
			: _toWindowsPowershellArgv(name, parsed[1 .. $]);
	}
	
	auto parser = PowershellCommandLineParser(args, core);
	try
	{
		parser.parse();
	}
	catch (CommandLineParseException e)
	{
		e.args = convert(parser.args);
		throw e;
	}
	return convert(parser.args);
}

/*******************************************************************************
 * PowerShell の規則で、コマンドラインを引数に分割する
 * 
 * `parseCommandLineArgumentsWindowsPowershell` は Windows PowerShell 5.1、
 * `parseCommandLineArgumentsPowershellCore` は PowerShell 7 の規則に従う。
 * 5.1 は、exe を起動するときに引数の中の `"` をエスケープしない。
 * そのため、JSON のように `"` を含む引数では、`target` が `argv` の場合の結果が大きく異なる。
 * - 変数(`$VAR`)や `$(...)` は展開せず、元の文字のまま残す。
 * - 先頭の呼び出し演算子(`&`)は読み飛ばす。
 * 
 * Limitations:
 *      - PowerShell 7 の `argv` は、既定の設定で通常の exe を起動した場合に合わせる。
 *        cmd.exe やバッチファイルなどを起動した場合とは異なる。
 *      - `target` が `shell` のとき、引数が配列であることは表せない。`-a b, c` の `b, c` は
 *        1つの配列だが、`,` を文字として残して `b,` と `c` に分ける。
 *        そのため、`-a "b," c` と区別できない。
 *      - 配列の要素の数値は変換しない。PowerShell 7 による `~` の展開も行わない。
 * Params:
 *      args   = コマンドライン。先頭はプログラム名とみなす
 *      target = 分割結果の種類。
 *               `argv` では、起動した exe が `CommandLineToArgvW` の規則で受け取る引数を求める。
 *               `shell` では、コマンドラインに組み立てる前の、PowerShell が解釈した値を求める。
 * Returns:
 *      プログラム名を先頭とする引数の配列
 * Throws:
 *      次の場合、`CommandLineParseException` を投げる
 *      - 引用符の外に、演算子 (`&` `|` `;` `<` `>` `(` `)` `{` `}`)、コメント、
 *        コマンドを区切る改行がある
 *      - 引用符や `$(...)` などが閉じていない
 *      - 配列の要素や、`-名前:` の値がない
 */
string[] parseCommandLineArgumentsWindowsPowershell(string args,
	CommandLineParseTarget target = CommandLineParseTarget.argv) pure @safe
{
	return _parsePowershell(args, target, false);
}

/// ditto
string[] parseCommandLineArgumentsPowershellCore(string args,
	CommandLineParseTarget target = CommandLineParseTarget.argv) pure @safe
{
	return _parsePowershell(args, target, true);
}

/// ditto
alias parseCommandLineArgumentsPowershell = parseCommandLineArgumentsPowershellCore;

/// ditto
alias parseCommandLineArgumentsPwsh = parseCommandLineArgumentsPowershellCore;

///
@safe unittest
{
	enum cmd = `curl.exe -d '{"a": "b c"}'`;
	assert(parseCommandLineArgumentsWindowsPowershell(cmd) == ["curl.exe", "-d", "{a: b", "c}"]);
	assert(parseCommandLineArgumentsPowershellCore(cmd) == ["curl.exe", "-d", `{"a": "b c"}`]);
	// シェルが解析した時点では、どちらも同じ
	assert(parseCommandLineArgumentsWindowsPowershell(cmd, CommandLineParseTarget.shell)
		== ["curl.exe", "-d", `{"a": "b c"}`]);
}

private void _enforceNoNul(in string[] args) pure @safe
{
	import std.exception: enforce;
	foreach (arg; args)
		enforce(!arg.representation.canFind('\0'), "Command line argument cannot contain NUL");
}

private bool _hasControlCharacter(string val) pure @safe
{
	import std.ascii: isControl;
	return val.representation.any!(a => isControl(a));
}

// 空ではなく、英数字と extra の文字だけでできているか
private bool _consistsOf(string val, string extra) pure @safe
{
	import std.ascii: isAlphaNum;
	return val.length != 0
		&& val.representation.all!(a => isAlphaNum(a) || extra.representation.canFind(a));
}

private size_t _countTrailingBackslashes(string val) pure nothrow @nogc @safe
{
	size_t cnt;
	while (cnt < val.length && val[$ - 1 - cnt] == '\\')
		cnt++;
	return cnt;
}

// " を \" にし、その直前と末尾の \ を2倍にする。"..." で囲んだときに元の値へ戻る
private string _escapeWindowsArgument(string val, bool escapesTail = true) pure @safe
{
	string ret;
	foreach (i, char c; val)
	{
		if (c == '"')
			ret ~= _repeatBackslash(_countTrailingBackslashes(val[0 .. i]) + 1);
		ret ~= c;
	}
	return escapesTail ? ret ~ _repeatBackslash(_countTrailingBackslashes(val)) : ret;
}

private void _enforceProgramName(string name) pure @safe
{
	import std.exception: enforce;
	enforce(!name.representation.canFind('"'), "Program name cannot contain `\"`");
}

private bool _needsWindowsQuote(string val) pure @safe
{
	return val.length == 0 || val.representation.any!(a => a <= ' ');
}

private string _buildPosix(in string[] args, bool bash) pure @safe
{
	import std.string: indexOf;
	
	static string quote(string val)
	{
		return "'" ~ val.replace("'", `'\''`) ~ "'";
	}
	
	static string quoteByAnsi(string val)
	{
		import std.ascii: isControl;
		string ret = "$'";
		foreach (char c; val)
		{
			const idx = "\a\b\x1B\f\n\r\t\v\\'".indexOf(c);
			if (idx >= 0)
			{
				ret ~= '\\';
				ret ~= `abefnrtv\'`[idx];
			}
			else if (isControl(c))
			{
				// 後ろに数字が続いても値が変わらないよう、必ず3桁にする
				ret ~= ['\\', cast(char)('0' + (c >> 6)), cast(char)('0' + (c >> 3 & 7)), cast(char)('0' + (c & 7))];
			}
			else
			{
				ret ~= c;
			}
		}
		return ret ~ "'";
	}
	
	_enforceNoNul(args);
	string[] ret;
	foreach (i, arg; args)
	{
		// 先頭の = を含む語は、プログラム名ではなく変数への代入になる
		if (_consistsOf(arg, i == 0 ? "_-+./:,@%" : "_-+./:,@%="))
		{
			ret ~= arg;
		}
		else if (bash && _hasControlCharacter(arg))
		{
			ret ~= quoteByAnsi(arg);
		}
		else
		{
			ret ~= quote(arg);
		}
	}
	return ret.join(" ");
}

private string _quotePowershell(string val) pure @safe
{
	import std.ascii: isAlphaNum;
	import std.string: indexOf;
	
	if (_consistsOf(val, `_-./\:=+`) && isAlphaNum(val[0]))
		return val;
	if (val.length > 1 && val[0] == '-' && _consistsOf(val, `_-=/\`))
		return val;
	const isDouble = _hasControlCharacter(val);
	string ret;
	for (size_t pos; pos < val.length; )
	{
		const start = pos;
		const c = _decodeAt(val, pos);
		const idx = isDouble ? "\a\b\f\n\r\t\v".indexOf(c) : -1;
		if (idx >= 0)
		{
			ret ~= '`';
			ret ~= "abfnrtv"[idx];
			continue;
		}
		if (isDouble && (c == '`' || c == '$' || _isPsDoubleQuote(c)))
			ret ~= '`';
		if (!isDouble && _isPsSingleQuote(c))
			ret ~= val[start .. pos];
		ret ~= val[start .. pos];
	}
	return isDouble ? `"` ~ ret ~ `"` : "'" ~ ret ~ "'";
}

private bool _hasSpace(string val) pure @safe
{
	for (size_t pos; pos < val.length; )
	{
		const c = _decodeAt(val, pos);
		if (_isWideBlank(c) || c == '\n' || c == '\r')
			return true;
	}
	return false;
}

/*******************************************************************************
 * Windows PowerShell 5.1 が値をエスケープせずに組み立てても、元の引数が届くように引用する
 */
private string _quoteWindowsPowershell(string val) pure @safe
{
	import std.exception: enforce;
	
	// 空文字列と --% は値のままでは渡されないため、値に引用符を含める
	if (val.length == 0 || val == "--%")
		return `'"` ~ val ~ `"'`;
	if (!_hasSpace(val))
		return _quotePowershell(_escapeWindowsArgument(val, false));
	const escaped = _escapeWindowsArgument(val);
	// 引用符の外に空白があれば PowerShell が全体を引用符で囲み、なければ何も加えない
	if (_hasUnquotedSpace(escaped, false))
		return _quotePowershell(escaped);
	// すべての空白が引用符の中にあると、1つの値では表せない。
	// 全体を引用符で囲み、空白で分けた複数の値として PowerShell に連結させる
	string[] ret;
	foreach (part; (`"` ~ escaped ~ `"`).splitter(' '))
	{
		enforce(!_hasUnquotedSpace(part, false) && part != "--%",
			"Command line argument cannot be represented in Windows PowerShell");
		ret ~= part.length == 0 ? "''" : _quotePowershell(part);
	}
	return ret.join(" ");
}

private string _buildPowershell(in string[] args, bool core) pure @safe
{
	import std.exception: enforce;
	_enforceNoNul(args);
	string ret;
	foreach (i, arg; args)
	{
		if (i == 0)
		{
			// 引用符で始まる文字列は、& がなければコマンドではなく式になる
			const name = _quotePowershell(arg);
			ret = name[0] == '\'' || name[0] == '"' || name[0] == '-' ? "& " ~ name : name;
			continue;
		}
		enforce(!core || arg != "--%", "Command line argument for PowerShell cannot be `--%`");
		ret ~= " " ~ (core ? _quotePowershell(arg) : _quoteWindowsPowershell(arg));
	}
	return ret;
}

/*******************************************************************************
 * 引数の配列から、コマンドラインを組み立てる
 *
 * 各関数は、対応する環境で実行したときに元の引数がそのまま届くように、
 * 引用符とエスケープを付ける。戻り値を、対応する `parseCommandLineArguments` 系の関数で
 * (`target` は既定値で)分割すると、元の配列に戻る。
 *
 * | 関数の接尾辞                 | 対象                                           |
 * |:-----------------------------|:-----------------------------------------------|
 * | `Win32Api`, `Windows`        | `CommandLineToArgvW`                           |
 * | `MsCrt`                      | Visual C++ の C ランタイム。`Win32Api` と同じ  |
 * | `Cmd`                        | cmd.exe                                        |
 * | `WindowsPowershell`          | Windows PowerShell 5.1                         |
 * | `PowershellCore`, `Powershell`, `Pwsh` | PowerShell 7                         |
 * | `Shell`                      | sh                                             |
 * | `Bash`, `Posix`, 接尾辞なし  | bash。改行などの制御文字は `$'...'` で表す     |
 *
 * Limitations:
 *      - cmd での環境変数(`%VAR%`、`!VAR!`)の展開は防げない。`%` と `!` はそのまま出力する。
 *      - 改行を含む引数を cmd に渡せるのは、バッチファイルか対話入力の場合だけで、
 *        `cmd /c` では使えない。
 * Params:
 *      args = 引数の配列。先頭はプログラム名とみなす
 * Returns:
 *      コマンドライン。空の配列に対しては空文字列
 * Throws:
 *      対象の環境で表せない引数がある場合、`Exception` を投げる
 *      - すべて: NUL を含む引数
 *      - Win32Api, MsCrt, Cmd: `"` を含むプログラム名
 *      - Cmd: CR を含む引数
 *      - WindowsPowershell: `"` と、タブや改行などを組み合わせた引数の一部
 *      - PowershellCore: `--%` という引数
 */
string buildCommandLineStringWin32Api(in string[] args) pure @safe
{
	_enforceNoNul(args);
	string ret;
	foreach (i, arg; args)
	{
		if (i == 0)
		{
			// プログラム名では \ に特別な意味がないため、エスケープしない
			_enforceProgramName(arg);
			ret = _needsWindowsQuote(arg) ? `"` ~ arg ~ `"` : arg;
		}
		else if (_needsWindowsQuote(arg) || arg.representation.canFind('"'))
		{
			ret ~= ` "` ~ _escapeWindowsArgument(arg) ~ `"`;
		}
		else
		{
			ret ~= " " ~ arg;
		}
	}
	return ret;
}

/// ditto
alias buildCommandLineStringWindows = buildCommandLineStringWin32Api;

/// ditto
alias buildCommandLineStringMsCrt = buildCommandLineStringWin32Api;

/// ditto
string buildCommandLineStringCmd(in string[] args) pure @safe
{
	import std.exception: enforce;
	import std.string: indexOf;
	_enforceNoNul(args);
	string ret;
	foreach (i, arg; args)
	{
		enforce(!arg.representation.canFind('\r'), "Command line argument for cmd cannot contain CR");
		if (i == 0)
		{
			_enforceProgramName(arg);
		}
		else
		{
			ret ~= " ";
		}
		if (_consistsOf(arg, `_-+./\:`))
		{
			ret ~= arg;
			continue;
		}
		const quoted = `"` ~ (i == 0 ? arg : _escapeWindowsArgument(arg)) ~ `"`;
		if (!arg.representation.any!(a => a == '"' || a == '\n'))
		{
			ret ~= quoted;
			continue;
		}
		// cmd は \" を知らず、引用符の中と外を誤るため、引用符も含めて ^ でエスケープする
		foreach (char c; quoted)
		{
			if (c == '\n')
			{
				ret ~= "^\n\n";
				continue;
			}
			if (`"&|<>^()`.indexOf(c) >= 0)
				ret ~= '^';
			ret ~= c;
		}
	}
	return ret;
}

/// ditto
string buildCommandLineStringWindowsPowershell(in string[] args) pure @safe
{
	return _buildPowershell(args, false);
}

/// ditto
string buildCommandLineStringPowershellCore(in string[] args) pure @safe
{
	return _buildPowershell(args, true);
}

/// ditto
alias buildCommandLineStringPowershell = buildCommandLineStringPowershellCore;

/// ditto
alias buildCommandLineStringPwsh = buildCommandLineStringPowershellCore;

/// ditto
string buildCommandLineStringShell(in string[] args) pure @safe
{
	return _buildPosix(args, false);
}

/// ditto
string buildCommandLineStringBash(in string[] args) pure @safe
{
	return _buildPosix(args, true);
}

/// ditto
alias buildCommandLineStringPosix = buildCommandLineStringBash;

/// ditto
alias buildCommandLineString = buildCommandLineStringPosix;

///
@safe unittest
{
	auto args = ["prog", `{"a": "b c"}`, "it's", "d\ne"];
	assert(buildCommandLineString(args) == `prog '{"a": "b c"}' 'it'\''s' $'d\ne'`);
	assert(buildCommandLineStringWindows(args) == `prog "{\"a\": \"b c\"}" it's ` ~ "\"d\ne\"");
	assert(buildCommandLineStringPwsh(args) == "prog '{\"a\": \"b c\"}' 'it''s' \"d`ne\"");
	assert(parseCommandLineArguments(buildCommandLineString(args)) == args);
}

version (unittest)
{
	// 分割の成功時と失敗時の結果を、期待値と比べる
	private struct CommandLineParseChecker
	{
		string[] function(string) pure @safe parse;
		
		void ok(string src, string[] expected, size_t line = __LINE__) const @safe
		{
			import std.format: format;
			const actual = parse(src);
			assert(actual == expected, format!"L%s: %(%s%) => %s"(line, [src], actual));
		}
		
		void ng(string src, string[] expected, size_t line = __LINE__) const @safe
		{
			import std.exception: collectException;
			import std.format: format;
			auto e = collectException!CommandLineParseException(parse(src));
			assert(e !is null, format!"L%s: %(%s%) は失敗するはず"(line, [src]));
			assert(e.args == expected, format!"L%s: %(%s%) => %s"(line, [src], e.args));
			assert(e.msg.length != 0);
		}
	}
}

// CommandLineToArgvW の規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsWin32Api(a)))
	{
		ok("", []);
		ok(" ", [""]);
		ok(`"`, [""]);
		ok("\x01a", ["", "a"]);
		ok("a b", ["a", "b"]);
		ok(`a\ b`, [`a\`, "b"]);
		ok(`"a b" c`, ["a b", "c"]);
		ok(`"a b"c d`, ["a b", "c", "d"]);
		ok(`a"b c"d e`, [`a"b`, "cd e"]);
		ok(`"a\" b`, [`a\`, "b"]);
		ok(`"C:\dir\" "b c"`, [`C:\dir\`, "b c"]);
		ok(`"a\"b" c`, [`a\`, "b c"]);
		ok(`"a""b" c`, ["a", "b", "c"]);
		ok(`a\" b" c`, [`a\"`, "b c"]);
		ok(`"" a`, ["", "a"]);
		ok(`"" ""`, ["", ""]);
		ok(`"`, [""]);
		ok(`"abc`, ["abc"]);
		ok(" a b", ["", "a", "b"]);
		ok("\ta", ["", "a"]);
		ok("\n", [""]);
		ok("a\nb c", ["a", "b", "c"]);
		ok("a\x01b c", ["a", "b", "c"]);
		ok("a\n\nb", ["a", "\nb"]);
		ok("\"a\"\nb", ["a", "\nb"]);
		ok(`x a"b c"d e`, ["x", "ab cd", "e"]);
		ok(`x "a"b"c d"`, ["x", "abc d"]);
		ok(`x "abc`, ["x", "abc"]);
		ok(`x ""`, ["x", ""]);
		ok(`x "`, ["x", ""]);
		ok(`x "" "" a`, ["x", "", "", "a"]);
		ok("x a\tb  \t c  ", ["x", "a", "b", "c"]);
		ok("x a\nb", ["x", "a\nb"]);
		ok("x a\u3000b", ["x", "a\u3000b"]);
		ok(`x a\b a\\b a\\\b`, ["x", `a\b`, `a\\b`, `a\\\b`]);
		ok(`x a\"b c`, ["x", `a"b`, "c"]);
		ok(`x a\\"b c" d`, ["x", `a\b c`, "d"]);
		ok(`x a\\\"b c`, ["x", `a\"b`, "c"]);
		ok(`x a\\\\"b c" d`, ["x", `a\\b c`, "d"]);
		ok(`x "a\"b c" d`, ["x", `a"b c`, "d"]);
		ok(`x "a\\" b`, ["x", `a\`, "b"]);
		ok(`x "a\\\"b" c`, ["x", `a\"b`, "c"]);
		ok(`x "\"" b`, ["x", `"`, "b"]);
		ok(`x "\"`, ["x", `"`]);
		ok(`x \ \\`, ["x", `\`, `\\`]);
		ok(`x "C:\my dir\" b`, ["x", `C:\my dir" b`]);
		ok(`x "C:\my dir\\" b`, ["x", `C:\my dir\`, "b"]);
		ok(`x "" b`, ["x", "", "b"]);
		ok(`x """ b`, ["x", `"`, "b"]);
		ok(`x """" b c" d`, ["x", `" b c`, "d"]);
		ok(`x """"" b`, ["x", `"`, "b"]);
		ok(`x """""" b`, ["x", `""`, "b"]);
		ok(`x """"""" b c" d`, ["x", `"" b c`, "d"]);
		ok(`x a""b c`, ["x", "ab", "c"]);
		ok(`x a""" b c`, ["x", `a"`, "b", "c"]);
		ok(`x "a""b" c`, ["x", `a"b c`]);
		ok(`x "a"" b" c`, ["x", `a"`, "b c"]);
		ok(`x "a"""b c" d`, ["x", `a"b c`, "d"]);
		ok(`x "a b"" c`, ["x", `a b"`, "c"]);
		ok(`x """a b""" c`, ["x", `"a`, `b"`, "c"]);
		ok(`x \""a b" c`, ["x", `"a b`, "c"]);
		ok(`x a"b"" c d`, ["x", `ab"`, "c", "d"]);
		ok(`x """" b`, ["x", `" b`]);
	}
}

// C ランタイムの規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsMsCrt(a)))
	{
		ok("", []);
		ok(" ", [""]);
		ok(`"`, [""]);
		ok("a b", ["a", "b"]);
		ok(`"a b"c d`, ["a bc", "d"]);
		ok(`a"b c"d e`, ["ab cd", "e"]);
		ok(`"a\" b`, [`a\`, "b"]);
		ok(`a\"b c" d`, [`a\b c`, "d"]);
		ok(`"a""b" c`, ["ab", "c"]);
		ok(" a b", ["", "a", "b"]);
		ok("a\nb c", ["a\nb", "c"]);
		ok(`x a\b a\"b "a\\" b`, ["x", `a\b`, `a"b`, `a\`, "b"]);
		ok(`x a"b"" c d`, ["x", `ab" c d`]);
		ok(`x "a""b" c`, ["x", `a"b`, "c"]);
		ok(`x "a"" b" c`, ["x", `a" b`, "c"]);
		ok(`x "" b`, ["x", "", "b"]);
		ok(`x """ b`, ["x", `" b`]);
		ok(`x """" b`, ["x", `"`, "b"]);
		ok(`x """a b""" c`, ["x", `"a b"`, "c"]);
		ok(`x a""b c`, ["x", "ab", "c"]);
		ok(`x "a b`, ["x", "a b"]);
		ok(`x "abc" d e`, ["x", "abc", "d", "e"]);
		ok(`x a\\b d"e f"g h`, ["x", `a\\b`, "de fg", "h"]);
		ok(`x a\\\"b c d`, ["x", `a\"b`, "c", "d"]);
		ok(`x a\\\\"b c" d e`, ["x", `a\\b c`, "d", "e"]);
	}
}

// cmd の規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsCmd(a)))
	{
		ok("", []);
		ok(" \r\n\t", []);
		ok("x a^\r\nb", ["x", "ab"]);
		ok("x a^\r\n\r\nb", ["x", "a\nb"]);
		ok("x a\r\n \r\n", ["x", "a"]);
		ng("2>a", []);
		ng("x a 2>b", ["x", "a"]);
		ng("&", []);
		ok("x a^ b", ["x", "a", "b"]);
		ok(`x a^b ^^ "a^b"`, ["x", "ab", "^", "a^b"]);
		ok("x a^&b ^| ^> c", ["x", "a&b", "|", ">", "c"]);
		ok(`x "a&b|c" d`, ["x", "a&b|c", "d"]);
		ok(`x "a ^& b"`, ["x", "a ^& b"]);
		ok(`x ^"a b^" c`, ["x", "a b", "c"]);
		ok(`x ^"a^&b^"`, ["x", "a&b"]);
		ok("x a^", ["x", "a"]);
		ok(`x "a^`, ["x", "a^"]);
		ok("x a^\nb c", ["x", "ab", "c"]);
		ok("x a ^\n& b", ["x", "a", "&", "b"]);
		ok("x a^\n\nb", ["x", "a\nb"]);
		ok("x a\rb", ["x", "ab"]);
		ok("x a,b;c=d (e) @f !g! %H% 'i j' #k", ["x", "a,b;c=d", "(e)", "@f", "!g!", "%H%", "'i", "j'", "#k"]);
		ng("x a&b", ["x", "a"]);
		ng("x a|b", ["x", "a"]);
		ng("x a > f", ["x", "a"]);
		ng("x a 2>f", ["x", "a"]);
		ng("x a2>f", ["x", "a2"]);
		ng("x a,2>f", ["x", "a,"]);
		ng("x a ^2>f", ["x", "a", "2"]);
		ng("x a 12>f", ["x", "a", "12"]);
		ng("x a\nb", ["x", "a"]);
		ng("x \"a\nb\"", ["x", "a"]);
		ok("\n x a\n", ["x", "a"]);
		ok(`x "a b`, ["x", "a b"]);
		ng(`x "a\"b & c"`, ["x", `a"b `]);
		ok(`x "a\"b ^& c"`, ["x", `a"b & c`]);
		ok(`x "a\"b ^& c\"d & e"`, ["x", `a"b & c"d & e`]);
		ok(`x "a""b & c"`, ["x", `a"b`, "&", "c"]);
		ok("x a,b;c=d", ["x", "a,b;c=d"]);
		ok(`x "a b" "c,d"`, ["x", "a b", "c,d"]);
		ok(`x "" b`, ["x", "", "b"]);
		ok(`x --opt=1 "--opt=a b"`, ["x", "--opt=1", "--opt=a b"]);
	}
}

// cmd の規則で、バッチファイルが受け取る引数
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsCmd(a, CommandLineParseTarget.shell)))
	{
		ok("", []);
		ok(" ,;=", []);
		ok("x\u3000a\u00A0b\u180Ec\u2000d", ["x", "a", "b", "c", "d"]);
		ok("\"x ", ["\"x "]);
		ok("x \"\xFFa b\"", ["x", "\"\xFFa b\""]);
		ok("x a b", ["x", "a", "b"]);
		ok("x a,b;c=d", ["x", "a", "b", "c", "d"]);
		ok("x a,,b , c", ["x", "a", "b", "c"]);
		ok(`x "a b" "c,d"`, ["x", `"a b"`, `"c,d"`]);
		ok(`x a"b c"d e`, ["x", `a"b c"d`, "e"]);
		ok(`x "" b`, ["x", `""`, "b"]);
		ok(`x "a""b c" d`, ["x", `"a""b c"`, "d"]);
		ok(`x a\"b c" d`, ["x", `a\"b c"`, "d"]);
		ok("x a^ b c^,d", ["x", "a", "b", "c", "d"]);
		ok(`x ^"a b^" c`, ["x", `"a b"`, "c"]);
		ok(`x "a^b" c^^d e^&f`, ["x", `"a^b"`, "c^d", "e&f"]);
		ok(`x --opt=1 "--opt=a b"`, ["x", "--opt", "1", `"--opt=a b"`]);
		ok("x *.d (a) 'b c' /d", ["x", "*.d", "(a)", "'b", "c'", "/d"]);
		ok(`x "a b`, ["x", `"a b`]);
		ok("x \"a\t", ["x", `"a`]);
		ok("x a^\n\nb c", ["x", "a", "b", "c"]);
		ng("x a b & c", ["x", "a", "b"]);
		ng("x a b 2>c", ["x", "a", "b"]);
	}
}

// sh の規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsShell(a)))
	{
		ok("", []);
		ok(" \t\n ", []);
		ng("x a $(b 'c", ["x", "a", "$(b 'c"]);
		ng("x a $(b \"c", ["x", "a", "$(b \"c"]);
		ng("x a $(b \"`c", ["x", "a", "$(b \"`c"]);
		ng("x a ${b", ["x", "a", "${b"]);
		ng("x a ${b$(", ["x", "a", "${b$("]);
		ng("x a `b", ["x", "a", "`b"]);
		ng(`x a "b\`, ["x", "a", `b\`]);
		ng(`x a "b`, ["x", "a", "b"]);
		ng("x a 'b", ["x", "a", "b"]);
		ng(`x $(a\`, ["x", `$(a\`]);
		ok(`x $(a "b)" 'c)' \) (d) # e)`~"\n) f", ["x", "$(a \"b)\" 'c)' \\) (d) # e)\n)", "f"]);
		ok("x \"a\\\nb\"", ["x", "ab"]);
		ok("x \"$(a \"b\" `c`)\" \"$\" $$ $${", ["x", "$(a \"b\" `c`)", "$", "$$", "$${"]);
		ng("&", []);
		ok(`x $'a\tb'`, ["x", `$a\tb`]);
		ok(`x $"a b"`, ["x", "$a b"]);
		ok("x $[1 + 2]", ["x", "$[1", "+", "2]"]);
		ng("x a 12>f", ["x", "a", "12"]);
		ng("x a {fd}>f", ["x", "a", "{fd}"]);
		ok(`x "${A:-'}" b`, ["x", "${A:-'}", "b"]);
	}
}

// bash の規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsBash(a)))
	{
		ok("", []);
		ok(" \t\n ", []);
		ng("x a $(b 'c", ["x", "a", "$(b 'c"]);
		ng("x a $(b \"c", ["x", "a", "$(b \"c"]);
		ng("x a $(b \"`c", ["x", "a", "$(b \"`c"]);
		ng("x a ${b", ["x", "a", "${b"]);
		ng("x a ${b$(", ["x", "a", "${b$("]);
		ng("x a `b", ["x", "a", "`b"]);
		ng(`x a "b\`, ["x", "a", `b\`]);
		ng(`x a "b`, ["x", "a", "b"]);
		ng("x a 'b", ["x", "a", "b"]);
		ng(`x $(a\`, ["x", `$(a\`]);
		ok(`x $(a "b)" 'c)' \) (d) # e)`~"\n) f", ["x", "$(a \"b)\" 'c)' \\) (d) # e)\n)", "f"]);
		ok("x \"a\\\nb\"", ["x", "ab"]);
		ok("x \"$(a \"b\" `c`)\" \"$\" $$ $${", ["x", "$(a \"b\" `c`)", "$", "$$", "$${"]);
		ng("&", []);
		ng("x a $[1 + [2]", ["x", "a", "$[1 + [2]"]);
		ng("x a $[1 + 'b", ["x", "a", "$[1 + 'b"]);
		ok("x $[1 + a[2] ] b", ["x", "$[1 + a[2] ]", "b"]);
		ok("x $(a $'b\\')') c", ["x", "$(a $'b\\')')", "c"]);
		ng("x a $'b\\", ["x", "a", "b\\"]);
		ng("x a {b_1}>c", ["x", "a"]);
		ng("x a {1b}>c", ["x", "a", "{1b}"]);
		ok(`x $'\u00e9\u3042\U0001F600\ud800'`, ["x", "\u00E9\u3042\U0001F600\xED\xA0\x80"]);
		ok(`x $'a\u0b' $'\x{41}\x{}b' $'\x{41b' $'\c?\c\\\q\xg\ug'`,
			["x", "a\v", "A", "\x1B", "\x7F\x1C\\q\\xg\\ug"]);
		ok("x a\t b", ["x", "a", "b"]);
		ok("x a\rb a\u00A0b a\u3000b", ["x", "a\rb", "a\u00A0b", "a\u3000b"]);
		ok(`x a\ b \"c \\ \#d`, ["x", "a b", `"c`, `\`, "#d"]);
		ok("x a\\\nb c", ["x", "ab", "c"]);
		ok(`x a\`, ["x", `a\`]);
		ok(`x 'a\b' 'a"b $c'`, ["x", `a\b`, `a"b $c`]);
		ok(`x 'a'\''b'`, ["x", "a'b"]);
		ok("x \"a\\$b \\`c \\\"d \\\\e \\f \\'g \\!h\"", ["x", "a$b `c \"d \\e \\f \\'g \\!h"]);
		ok("x \"a\\\nb\"", ["x", "ab"]);
		ok("x 'a\\\nb'", ["x", "a\\\nb"]);
		ok(`x "a'b"'c"d'e`, ["x", `a'bc"de`]);
		ok(`x -x"a b"=c'd e'`, ["x", "-xa b=cd e"]);
		ok(`x "" '' a""`, ["x", "", "", "a"]);
		ok("x \"a\nb\"", ["x", "a\nb"]);
		ng(`x a "b c`, ["x", "a", "b c"]);
		ng(`x a "`, ["x", "a", ""]);
		ng("x a 'b c", ["x", "a", "b c"]);
		ng(`x a "b\`, ["x", "a", `b\`]);
		ng("x a;b", ["x", "a"]);
		ng("x a&&b", ["x", "a"]);
		ng("x a(b)", ["x", "a"]);
		ng("x a>f", ["x", "a"]);
		ng("x a 2>f", ["x", "a"]);
		ng("x a2>f", ["x", "a2"]);
		ng("x a 2 >f", ["x", "a", "2"]);
		ng(`x a "2">f`, ["x", "a", "2"]);
		ng("x a #b", ["x", "a"]);
		ok(`x a#b ''#c \#d`, ["x", "a#b", "#c", "#d"]);
		ok("x {a,b} a{1..3} ~ *.d [ab] !c d=e %F% g^h",
			["x", "{a,b}", "a{1..3}", "~", "*.d", "[ab]", "!c", "d=e", "%F%", "g^h"]);
		ng("x a\nb", ["x", "a"]);
		ok("\nx a\n", ["x", "a"]);
		ok(`x $A "$A b" \$A '$A' $ a$`, ["x", "$A", "$A b", "$A", "$A", "$", "a$"]);
		ok("x ${A:-b c}d", ["x", "${A:-b c}d"]);
		ok(`x "${A:-"b c"}" e`, ["x", `${A:-"b c"}`, "e"]);
		ok("x ${A:-'}'} b", ["x", "${A:-'}'}", "b"]);
		ok("x $(p a b)c", ["x", "$(p a b)c"]);
		ok(`x "$(p "a  b")" c`, ["x", `$(p "a  b")`, "c"]);
		ok(`x $(p ")") b`, ["x", `$(p ")")`, "b"]);
		ok("x $(p $(q r) s) t", ["x", "$(p $(q r) s)", "t"]);
		ok("x $(p # )\nq) r", ["x", "$(p # )\nq)", "r"]);
		ok("x $(( (1 + 2) * 3 )) a", ["x", "$(( (1 + 2) * 3 ))", "a"]);
		ok("x `p a b`c", ["x", "`p a b`c"]);
		ok("x \"`p \"a b\"`\"", ["x", "`p \"a b\"`"]);
		ok("x `p \\`q r\\` s` t", ["x", "`p \\`q r\\` s`", "t"]);
		ng("x a $(b c", ["x", "a", "$(b c"]);
		ng("x a ${b c", ["x", "a", "${b c"]);
		ng("x a `b c", ["x", "a", "`b c"]);
		ok(`x $'a\tb'`, ["x", "a\tb"]);
		ng(`x a $"b c"`, ["x", "a"]);
		ok("x $[1 + 2] a", ["x", "$[1 + 2]", "a"]);
		ng("x a 12>f", ["x", "a"]);
		ng("x a {fd}>f", ["x", "a"]);
		ng("x a x{fd}>f", ["x", "a", "x{fd}"]);
		ng(`x "${A:-'}" b`, ["x", `${A:-'}" b`]);
		ok(`x $'a\nb\tc\e'`, ["x", "a\nb\tc\x1B"]);
		ok(`x $'\'\"\?\\'`, ["x", `'"?\`]);
		ok(`x $'\101\1012\x41\x4a4\x{41}'`, ["x", "AA2AJ4A"]);
		ok(`x $'\u3042\u41g\U0001F600'`, ["x", "\u3042Ag\U0001F600"]);
		ok(`x $'\xe3\x81\x82'`, ["x", "\u3042"]);
		ok(`x $'\cA\c[z'`, ["x", "\x01\x1Bz"]);
		ok(`x $'a\x{141}b' $'a\x{}b'c $'\x{4g}'`, ["x", "aAb", "ac", "\x04g}"]);
		ok(`x $'a\400b'c $'a\u0000b'c $'a\c@b'c`, ["x", "ac", "ac", "ac"]);
		ok(`x $'a\0b'c d`, ["x", "ac", "d"]);
		ok(`x $'\q\8\xg\ug'`, ["x", `\q\8\xg\ug`]);
		ok(`x a$'b c'd "$'a\n'" \$'e'`, ["x", "ab cd", `$'a\n'`, "$e"]);
		ng("x a $'b c", ["x", "a", "b c"]);
		ng(`x a $'b\'`, ["x", "a", "b'"]);
		ng(`x a <<<"b c" d`, ["x", "a"]);
		ng("x a <<b", ["x", "a"]);
		ng("x a <(b c) d", ["x", "a"]);
		ng("x a >(b)", ["x", "a"]);
		ng(`x a $"b c" d`, ["x", "a"]);
	}
}

// Windows PowerShell 5.1 の規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsWindowsPowershell(a)))
	{
		ok("", []);
		ok(" \t\r\n", []);
		ok("-x: a", ["-x:", "a"]);
		ok("x,a b", ["x,a", "b"]);
		ng("&&", []);
		ng("x a `", ["x", "a"]);
		ng("x a\n,b", ["x", "a"]);
		ng("x a -b:\n", ["x", "a", "-b:"]);
		ng("x a ${b`", ["x", "a", "${b`"]);
		ng("x a $(b (c)", ["x", "a", "$(b (c)"]);
		ng("x a \"$(b `) (c)", ["x", "a", "$(b `) (c)"]);
		ng("x a \"b`", ["x", "a", "b"]);
		ng("x a @'\rb\n'@", ["x", "a"]);
		ok("x a\u3000`\u3000b", ["x", "a", "b"]);
		ok("x a `\r\nb", ["x", "a", "b"]);
		ok("x \u2013\u2013 -a:b", ["x", "\u2013\u2013", "-a:", "b"]);
		ok("x a\xFF b", ["x", "a\xFF", "b"]);
		ok("x $(a 'b)' \"c)\" `) (d)) e", ["x", "$(a 'b)' c) `) (d))", "e"]);
		ok("x @'\r\na\r\nb\r\n'@", ["x", "a\r\nb"]);
		ok("x @\"\n`$a`n${b}\n\"@", ["x", "$a\n${b}"]);
		ok(`curl.exe -d '{"a":"b"}'`, ["curl.exe", "-d", "{a:b}"]);
		ok(`curl.exe -d '{"a": "b c"}'`, ["curl.exe", "-d", "{a: b", "c}"]);
		ok("curl.exe -d \"{`\"a`\":`\"b`\"}\"", ["curl.exe", "-d", "{a:b}"]);
		ok(`curl.exe -d "{""a"":""b""}"`, ["curl.exe", "-d", "{a:b}"]);
		ok(`curl.exe -d '{\"a\":\"b\"}'`, ["curl.exe", "-d", `{"a":"b"}`]);
		ok(`curl.exe -d '{\"a\": \"b c\"}'`, ["curl.exe", "-d", `{"a": "b c"}`]);
		ok("x a '' b", ["x", "a", "b"]);
		ok(`x 'a"b'`, ["x", "ab"]);
		ok(`x 'a b"c d" e'`, ["x", "a bc", "d e"]);
		ok(`x '"a b"'`, ["x", "a b"]);
		ok(`x '"a" b'`, ["x", "a b"]);
		ok(`x '""'`, ["x", ""]);
		ok(`x 'a "" b'`, ["x", `a "`, "b"]);
		ok(`x 'a\" b'`, ["x", `a"`, "b"]);
		ok(`x 'a\" b\" c'`, ["x", `a" b" c`]);
		ok(`x 'a b\'`, ["x", `a b"`]);
		ok(`x 'a b\\'`, ["x", `a b\`]);
		ok(`x 'a\'`, ["x", `a\`]);
		ok(`x -x:'a b' -x:'a"b' -x:''`, ["x", "-x:a b", "-x:ab -x:"]);
		ok("x `e \"a`eb\"", ["x", "e", "aeb"]);
		ok("x \"`u{41}\"", ["x", "u{41}"]);
		ng("x a`u{41}b", ["x", "au"]);
		ok("x $a=b", ["x", "$a=b"]);
		ok("x a\tb\u00A0c\u3000d", ["x", "a", "b", "c", "d"]);
		ng("x a\nb", ["x", "a"]);
		ng("x a\rb", ["x", "a"]);
		ok("\n x a\n", ["x", "a"]);
		ok("x 'a b' 'a''b' 'a`b \"c\"'", ["x", "a b", "a'b", "a`b c"]);
		ok(`x "a b" "a""b" "a'b"`, ["x", "a b", "ab a'b"]);
		ok(`x "" ''`, ["x"]);
		ok(`x "C:\a b\" c`, ["x", `C:\a b" c`]);
		ok("x \u201Ca b\u201D \u2018c d\u201B \"e\u201D", ["x", "a b", "c d", "e"]);
		ok("x \"a\u201C\"b\" '\u2019\u2018c'", ["x", "ab \u2018c"]);
		ok("x \"a\nb\"", ["x", "a\nb"]);
		ng(`x a "b c`, ["x", "a", "b c"]);
		ng(`x a "`, ["x", "a"]);
		ng("x a 'b c", ["x", "a", "b c"]);
		ng("x a \"b`\"", ["x", "a", "b"]);
		ok(`x "a b"c`, ["x", "a b", "c"]);
		ok(`x 'a'"b"`, ["x", "a", "b"]);
		ok(`x ""a`, ["x", "a"]);
		ok(`x "a"b"c d"`, ["x", "a", "bc d"]);
		ok(`x "a b"/c`, ["x", "a b", "/c"]);
		ok(`x a"b c"d`, ["x", "ab cd"]);
		ok(`x a'b c'"d e"`, ["x", "ab cd e"]);
		ok(`x --a="b c"`, ["x", "--a=b c"]);
		ok("x $(a b)c", ["x", "$(a b)", "c"]);
		ok("x a$(b c)d", ["x", "a$(b c)d"]);
		ng(`x "a"#b`, ["x", "a"]);
		ok("x a`tb \"a`tb\" `q `Tb", ["x", "a\tb", "a\tb", "q", "Tb"]);
		ok("x a` b a`\"b `$c `#d e`,f", ["x", "a b", "ab $c #d e,f"]);
		ok("x a`;b a`|b a`&b a`(b", ["x", "a;b", "a|b", "a&b", "a(b"]);
		ok("x ` a", ["x", "a"]);
		ok("x a `\nb", ["x", "a", "b"]);
		ok("x a`\nb", ["x", "a\nb"]);
		ok("x a`", ["x", "a`"]);
		ng("x a `", ["x", "a"]);
		ok("x -a.b -a[1] -a=1.2.3", ["x", "-a", ".b", "-a", "[1]", "-a=1", ".2.3"]);
		ok("x --a.b -1.2 -.a - --", ["x", "--a.b", "-1.2", "-.a", "-", "--"]);
		ok(`x -a:b.c -a:"b c"d -a: b`, ["x", "-a:b.c", "-a:b c", "d", "-a:", "b"]);
		ok("x -a: -b:c", ["x", "-a:", "-b:", "c"]);
		ng("x a -b:", ["x", "a", "-b:"]);
		ok("x -- -a:b -c.d", ["x", "--", "-a:", "b", "-c", ".d"]);
		ok("x -a:-a: b", ["x", "-a:-a:", "b"]);
		ok(`x -a'b'.c -a"b c".d`, ["x", "-ab.c", "-ab c.d"]);
		ok("x -a`.b", ["x", "-a`", ".b"]);
		ok("x \u2013a.b", ["x", "\u2013a", ".b"]);
		ok("x `-a.b \"-a.b\"", ["x", "-a.b", "-a.b"]);
		ok("-a:b.c d", ["-a:b.c", "d"]);
		ok("-a: b", ["-a:", "b"]);
		ok("x ]a ]] a]b", ["x", "]", "a", "]", "]", "a]b"]);
		ok("x .'a b' .$c .d .. ..e", ["x", ".", "a b", ".", "$c", ".d", "..", "..e"]);
		ok("x a#b a<b a>b a2>b", ["x", "a#b", "a<b", "a>b", "a2>b"]);
		ng("x a #b", ["x", "a"]);
		ng("x a >b", ["x", "a"]);
		ng("x a 2>b", ["x", "a"]);
		ng("x a *>b", ["x", "a"]);
		ok("x a 7>b 12>c", ["x", "a", "7>b", "12>c"]);
		ng("x a <b", ["x", "a"]);
		ok(`& "a b.exe" c`, ["a b.exe", "c"]);
		ok(`"a b.exe" c`, ["a b.exe", "c"]);
		ng("x a;b", ["x", "a"]);
		ng("x a|b", ["x", "a"]);
		ng("x a&b", ["x", "a"]);
		ng("x a&&b", ["x", "a"]);
		ng("x a (b c)", ["x", "a"]);
		ng("x a(b)", ["x", "a"]);
		ng("x a {b}", ["x", "a"]);
		ng("x a @(b)", ["x", "a"]);
		ok("x $a \"$a b\" $a/b c$a `$a '$a' $ d$", ["x", "$a", "$a b", "$a/b", "c$a", "$a", "$a", "$", "d$"]);
		ok(`x ${a b}c "${a b}c"`, ["x", "${a b}c", "${a b}c"]);
		ok(`x $(a "b) c" d) e`, ["x", "$(a b)", "c d)", "e"]);
		ok(`x "$(a (b) "c d")e"`, ["x", "$(a (b) c", "d)e"]);
		ng(`x "$(a ")")"`, ["x", "$(a )"]);
		ok("x @a a@b %A% *.d ~ [ab] !c =d", ["x", "@a", "a@b", "%A%", "*.d", "~", "[ab]", "!c", "=d"]);
		ng("x a $(b c", ["x", "a", "$(b c"]);
		ng("x a ${b c", ["x", "a", "${b c"]);
		ok("x a,b 1,2", ["x", "a,b", "1,2"]);
		ok("x a, b", ["x", "a", "b"]);
		ok("x a , b", ["x", "a", "b"]);
		ok("x a ,b", ["x", "a", "b"]);
		ok("x a, b,c", ["x", "a", "b", "c"]);
		ok("x 'a','b'", ["x", "a,b"]);
		ok(`x "a b",c`, ["x", "a b,c"]);
		ok("x c,'a b'", ["x", "c,a b"]);
		ok(`x "a b","c d"`, ["x", "a b,c d"]);
		ok(`x "a b", "c d"`, ["x", "a b", "c d"]);
		ok(`x "a b","c d",e`, ["x", "a b,c d,e"]);
		ok(`x "a b",c,"d e"`, ["x", "a b,c,d e"]);
		ok("x '',a", ["x", "a"]);
		ok("x a,''", ["x", "a"]);
		ok("x 'a b','',c", ["x", "a b,c"]);
		ok(`x 'a "b"',c`, ["x", "a b,c"]);
		ok(`x 'a"b','c d'`, ["x", "ab,c", "d"]);
		ok(`x 'a\" b',c`, ["x", `a"`, "b,c"]);
		ok(`x 'a b\','c d'`, ["x", `a b",c`, "d"]);
		ok(`x "a,b",c`, ["x", "a,b,c"]);
		ok("x a`,b,c", ["x", "a,b,c"]);
		ok(`x a,"b c"d`, ["x", "a,b c", "d"]);
		ok(`x "a"b,c`, ["x", "a", "b,c"]);
		ok("x a,\nb", ["x", "a", "b"]);
		ok("x a,\tb", ["x", "a", "b"]);
		ok("x a,-y:b", ["x", "a,-y:", "b"]);
		ok("x a,-y.b", ["x", "a,-y", ".b"]);
		ok("x a,--% b", ["x", "a,--%", "b"]);
		ok("x -x:a,b", ["x", "-x:a,b"]);
		ok(`x -x:"b c",d`, ["x", "-x:b c,d"]);
		ok(`x -x: "b c",d`, ["x", "-x:", "b c,d"]);
		ok("x -x:b , c", ["x", "-x:b", "c"]);
		ng("x a,", ["x", "a"]);
		ng("x ,a", ["x"]);
		ng("x a,,b", ["x", "a"]);
		ng("x -a,b", ["x", "-a"]);
		ok("x @'\na \"b\" ''c''\n'@ d", ["x", "a b ''c''", "d"]);
		ok("x @\"\na \"b\" `t$c\n\"@d", ["x", "a b \t$c", "d"]);
		ok("x @'\na\nb\n'@", ["x", "a\nb"]);
		ok("x @'\n'@", ["x"]);
		ng("x a @'b'", ["x", "a"]);
		ng("x a @'\nb", ["x", "a", "b"]);
		ok("x a@'b c'", ["x", "a@b c"]);
		ok("x a --% b \"c d\" 'e' `f; g & h > i", ["x", "a", "b", "c d", "'e'", "`f;", "g", "&", "h", ">", "i"]);
		ok(`x --% {"a":"b c"}`, ["x", "{a:b c}"]);
		ok(`x --% a\"b`, ["x", `a"b`]);
		ok("x a --%", ["x", "a"]);
		ng("x --% a | b", ["x", "a"]);
		ok(`x --% "a | b" c`, ["x", "a | b", "c"]);
		ng("x --% a && b", ["x", "a"]);
		ok("x --%a b--%", ["x", "--%a", "b--%"]);
		ok("x `--% 'a b'", ["x", "'a", "b'"]);
		ok(`x --%,a "b c"`, ["x", ",a", "b c"]);
		ok("x a --%''", ["x", "a"]);
		ok("x a --%'',b", ["x", "a", ",b"]);
		ok("x a --%''b c", ["x", "a", "--%b", "c"]);
		ok("x -x:--% 'a b'", ["x", "-x:", "a", "b"]);
		ok("x '--%' 'a b' c", ["x", "a", "b", "c"]);
	}
}

// Windows PowerShell 5.1 が解釈した値
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsWindowsPowershell(a, CommandLineParseTarget.shell)))
	{
		ok(`curl.exe -d '{"a": "b c"}'`, ["curl.exe", "-d", `{"a": "b c"}`]);
		ok(`curl.exe -d '{\"a\":\"b\"}'`, ["curl.exe", "-d", `{\"a\":\"b\"}`]);
		ok(`x a '' "b c"`, ["x", "a", "", "b c"]);
		ok(`x 'a b\'`, ["x", `a b\`]);
		ok(`x -x:'a "b"'`, ["x", `-x:a "b"`]);
		ok("x a, b", ["x", "a,", "b"]);
		ok("x a,b", ["x", "a,b"]);
		ok("x a , b", ["x", "a", ",", "b"]);
		ok("x a ,b", ["x", "a", ",b"]);
		ok(`x 'a b', "c d"`, ["x", "a b,", "c d"]);
		ok("x -a b, c", ["x", "-a", "b,", "c"]);
		ok(`x -a "b," "c"`, ["x", "-a", "b,", "c"]);
		ok(`x "a b",c,''`, ["x", "a b,c,"]);
		ok("x 'a,b',c", ["x", "a,b,c"]);
		ok("x -x:a,b", ["x", "-x:a,b"]);
		ok(`x a --% b "c d" 'e'`, ["x", "a", "--%", `b "c d" 'e'`]);
		ok("x a --%", ["x", "a", "--%", ""]);
		ok("x '--%' 'a b'", ["x", "--%", "a b"]);
		ok("x `e $a=b", ["x", "e", "$a=b"]);
		ng(`x a "b" | c`, ["x", "a", "b"]);
	}
}

// PowerShell 7 の規則
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsPowershellCore(a)))
	{
		ok("", []);
		ok(" \t\r\n", []);
		ok("-x: a", ["-x:", "a"]);
		ok("x,a b", ["x,a", "b"]);
		ng("&&", []);
		ng("x a `", ["x", "a"]);
		ng("x a\n,b", ["x", "a"]);
		ng("x a -b:\n", ["x", "a", "-b:"]);
		ng("x a ${b`", ["x", "a", "${b`"]);
		ng("x a $(b (c)", ["x", "a", "$(b (c)"]);
		ng("x a \"$(b `) (c)", ["x", "a", "$(b `) (c)"]);
		ng("x a \"b`", ["x", "a", "b"]);
		ng("x a @'\rb\n'@", ["x", "a"]);
		ok("x a\u3000`\u3000b", ["x", "a", "b"]);
		ok("x a `\r\nb", ["x", "a", "b"]);
		ok("x \u2013\u2013 -a:b", ["x", "\u2013\u2013", "-a:", "b"]);
		ok("x a\xFF b", ["x", "a\xFF", "b"]);
		ok("x $(a 'b)' \"c)\" `) (d)) e", ["x", "$(a 'b)' \"c)\" `) (d))", "e"]);
		ok("x @'\r\na\r\nb\r\n'@", ["x", "a\r\nb"]);
		ok("x @\"\n`$a`n${b}\n\"@", ["x", "$a\n${b}"]);
		ok(`curl.exe -d '{"a":"b"}'`, ["curl.exe", "-d", `{"a":"b"}`]);
		ok(`curl.exe -d '{"a": "b c"}'`, ["curl.exe", "-d", `{"a": "b c"}`]);
		ok("curl.exe -d \"{`\"a`\":`\"b`\"}\"", ["curl.exe", "-d", `{"a":"b"}`]);
		ok(`curl.exe -d "{""a"":""b""}"`, ["curl.exe", "-d", `{"a":"b"}`]);
		ok(`curl.exe -d '{\"a\":\"b\"}'`, ["curl.exe", "-d", `{\"a\":\"b\"}`]);
		ok(`curl.exe -d '{\"a\": \"b c\"}'`, ["curl.exe", "-d", `{\"a\": \"b c\"}`]);
		ok("x a '' b", ["x", "a", "", "b"]);
		ok(`x 'a"b'`, ["x", `a"b`]);
		ok(`x 'a b"c d" e'`, ["x", `a b"c d" e`]);
		ok(`x '"a b"'`, ["x", `"a b"`]);
		ok(`x '"a" b'`, ["x", `"a" b`]);
		ok(`x '""'`, ["x", `""`]);
		ok(`x 'a "" b'`, ["x", `a "" b`]);
		ok(`x 'a\" b'`, ["x", `a\" b`]);
		ok(`x 'a\" b\" c'`, ["x", `a\" b\" c`]);
		ok(`x 'a b\'`, ["x", `a b\`]);
		ok(`x 'a b\\'`, ["x", `a b\\`]);
		ok(`x 'a\'`, ["x", `a\`]);
		ok(`x -x:'a b' -x:'a"b' -x:''`, ["x", "-x:a b", `-x:a"b`, "-x:"]);
		ok("x `e \"a`eb\"", ["x", "\x1B", "a\x1Bb"]);
		ok("x \"`u{41}\" `u{1F600}", ["x", "A", "\U0001F600"]);
		ok("x a`u{41}b", ["x", "aAb"]);
		ng("x a `u{}", ["x", "a"]);
		ng("x a \"`u{110000}\"", ["x", "a", ""]);
		ok(`x $a=b $env:c="d e" ${a}=b x$a=b`, ["x", "$a", "=b", "$env:c", "=d e", "${a}=b", "x$a=b"]);
		ok("x a\tb\u00A0c\u3000d", ["x", "a", "b", "c", "d"]);
		ng("x a\nb", ["x", "a"]);
		ng("x a\rb", ["x", "a"]);
		ok("\n x a\n", ["x", "a"]);
		ok("x 'a b' 'a''b' 'a`b \"c\"'", ["x", "a b", "a'b", "a`b \"c\""]);
		ok(`x "a b" "a""b" "a'b"`, ["x", "a b", `a"b`, "a'b"]);
		ok(`x "" ''`, ["x", "", ""]);
		ok(`x "C:\a b\" c`, ["x", `C:\a b\`, "c"]);
		ok("x \u201Ca b\u201D \u2018c d\u201B \"e\u201D", ["x", "a b", "c d", "e"]);
		ok("x \"a\u201C\"b\" '\u2019\u2018c'", ["x", `a"b`, "\u2018c"]);
		ok("x \"a\nb\"", ["x", "a\nb"]);
		ng(`x a "b c`, ["x", "a", "b c"]);
		ng(`x a "`, ["x", "a", ""]);
		ng("x a 'b c", ["x", "a", "b c"]);
		ng("x a \"b`\"", ["x", "a", `b"`]);
		ok(`x "a b"c`, ["x", "a b", "c"]);
		ok(`x 'a'"b"`, ["x", "a", "b"]);
		ok(`x ""a`, ["x", "", "a"]);
		ok(`x "a"b"c d"`, ["x", "a", "bc d"]);
		ok(`x "a b"/c`, ["x", "a b", "/c"]);
		ok(`x a"b c"d`, ["x", "ab cd"]);
		ok(`x a'b c'"d e"`, ["x", "ab cd e"]);
		ok(`x --a="b c"`, ["x", "--a=b c"]);
		ok("x $(a b)c", ["x", "$(a b)", "c"]);
		ok("x a$(b c)d", ["x", "a$(b c)d"]);
		ng(`x "a"#b`, ["x", "a"]);
		ok("x a`tb \"a`tb\" `q `Tb", ["x", "a\tb", "a\tb", "q", "Tb"]);
		ok("x a` b a`\"b `$c `#d e`,f", ["x", "a b", `a"b`, "$c", "#d", "e,f"]);
		ok("x a`;b a`|b a`&b a`(b", ["x", "a;b", "a|b", "a&b", "a(b"]);
		ok("x ` a", ["x", "a"]);
		ok("x a `\nb", ["x", "a", "b"]);
		ok("x a`\nb", ["x", "a\nb"]);
		ok("x a`", ["x", "a`"]);
		ng("x a `", ["x", "a"]);
		ok("x -a.b -a[1] -a=1.2.3", ["x", "-a", ".b", "-a", "[1]", "-a=1", ".2.3"]);
		ok("x --a.b -1.2 -.a - --", ["x", "--a.b", "-1.2", "-.a", "-", "--"]);
		ok(`x -a:b.c -a:"b c"d -a: b`, ["x", "-a:b.c", "-a:b c", "d", "-a:", "b"]);
		ok("x -a: -b:c", ["x", "-a:", "-b:", "c"]);
		ng("x a -b:", ["x", "a", "-b:"]);
		ok("x -- -a:b -c.d", ["x", "--", "-a:", "b", "-c", ".d"]);
		ok("x -a:-a: b", ["x", "b"]);
		ok(`x -a'b'.c -a"b c".d`, ["x", "-ab.c", "-ab c.d"]);
		ok("x -a`.b", ["x", "-a`", ".b"]);
		ok("x \u2013a.b", ["x", "\u2013a", ".b"]);
		ok("x `-a.b \"-a.b\"", ["x", "-a.b", "-a.b"]);
		ok("-a:b.c d", ["-a:b.c", "d"]);
		ok("-a: b", ["-a:", "b"]);
		ok("x ]a ]] a]b", ["x", "]", "a", "]", "]", "a]b"]);
		ok("x .'a b' .$c .d .. ..e", ["x", ".", "a b", ".", "$c", ".d", "..", "..e"]);
		ok("x a#b a<b a>b a2>b", ["x", "a#b", "a<b", "a>b", "a2>b"]);
		ng("x a #b", ["x", "a"]);
		ng("x a >b", ["x", "a"]);
		ng("x a 2>b", ["x", "a"]);
		ng("x a *>b", ["x", "a"]);
		ok("x a 7>b 12>c", ["x", "a", "7>b", "12>c"]);
		ng("x a <b", ["x", "a"]);
		ok(`& "a b.exe" c`, ["a b.exe", "c"]);
		ok(`"a b.exe" c`, ["a b.exe", "c"]);
		ng("x a;b", ["x", "a"]);
		ng("x a|b", ["x", "a"]);
		ng("x a&b", ["x", "a"]);
		ng("x a&&b", ["x", "a"]);
		ng("x a (b c)", ["x", "a"]);
		ng("x a(b)", ["x", "a"]);
		ng("x a {b}", ["x", "a"]);
		ng("x a @(b)", ["x", "a"]);
		ok("x $a \"$a b\" $a/b c$a `$a '$a' $ d$", ["x", "$a", "$a b", "$a/b", "c$a", "$a", "$a", "$", "d$"]);
		ok(`x ${a b}c "${a b}c"`, ["x", "${a b}c", "${a b}c"]);
		ok(`x $(a "b) c" d) e`, ["x", `$(a "b) c" d)`, "e"]);
		ok(`x "$(a (b) "c d")e"`, ["x", `$(a (b) "c d")e`]);
		ng(`x "$(a ")")"`, ["x", `$(a ")`]);
		ok("x @a a@b %A% *.d ~ [ab] !c =d", ["x", "@a", "a@b", "%A%", "*.d", "~", "[ab]", "!c", "=d"]);
		ng("x a $(b c", ["x", "a", "$(b c"]);
		ng("x a ${b c", ["x", "a", "${b c"]);
		ok("x a,b 1,2", ["x", "a,b", "1,2"]);
		ok("x a, b", ["x", "a,", "b"]);
		ok("x a , b", ["x", "a", ",", "b"]);
		ok("x a ,b", ["x", "a", ",b"]);
		ok("x a, b,c", ["x", "a,", "b,c"]);
		ok("x 'a','b'", ["x", "'a','b'"]);
		ok(`x "a b",c`, ["x", "a b", `"a`, `b",c`]);
		ok("x c,'a b'", ["x", "c,'a", "b'"]);
		ok(`x "a b","c d"`, ["x", "a b", "c d"]);
		ok(`x "a b", "c d"`, ["x", "a b", "c d"]);
		ok(`x "a b","c d",e`, ["x", "a b", "c d", `"a`, `b","c`, `d",e`]);
		ok(`x "a b",c,"d e"`, ["x", "a b", `"a`, `b",c,"d`, `e"`]);
		ok("x '',a", ["x", "", "'',a"]);
		ok("x a,''", ["x", "a,''"]);
		ok("x 'a b','',c", ["x", "a b", "", "'a", "b','',c"]);
		ok(`x 'a "b"',c`, ["x", `a "b"`, "'a", `"b"',c`]);
		ok(`x 'a"b','c d'`, ["x", `'a"b','c`, "d'"]);
		ok(`x 'a\" b',c`, ["x", `a\" b`, `'a\"`, "b',c"]);
		ok(`x 'a b\','c d'`, ["x", `a b\`, "c d"]);
		ok(`x "a,b",c`, ["x", `"a,b",c`]);
		ok("x a`,b,c", ["x", "a`,b,c"]);
		ok(`x a,"b c"d`, ["x", `a,"b`, `c"`, "d"]);
		ok(`x "a"b,c`, ["x", "a", "b,c"]);
		ok("x a,\nb", ["x", "a,\nb"]);
		ok("x a,\tb", ["x", "a,\tb"]);
		ok("x a,-y:b", ["x", "a,-y:", "b"]);
		ok("x a,-y.b", ["x", "a,-y", ".b"]);
		ok("x a,--% b", ["x", "a,--%", "b"]);
		ok("x -x:a,b", ["x", "-x:a,b"]);
		ok(`x -x:"b c",d`, ["x", "-x:b c", `-x:"b`, `-x:c",d`]);
		ok(`x -x: "b c",d`, ["x", "-x:", "b c", "-x:", `"b`, "-x:", `c",d`]);
		ok("x -x:b , c", ["x", "-x:b", "-x:,", "-x:c"]);
		ng("x a,", ["x", "a"]);
		ng("x ,a", ["x"]);
		ng("x a,,b", ["x", "a"]);
		ng("x -a,b", ["x", "-a"]);
		ok("x @'\na \"b\" ''c''\n'@ d", ["x", `a "b" ''c''`, "d"]);
		ok("x @\"\na \"b\" `t$c\n\"@d", ["x", "a \"b\" \t$c", "d"]);
		ok("x @'\na\nb\n'@", ["x", "a\nb"]);
		ok("x @'\n'@", ["x", ""]);
		ng("x a @'b'", ["x", "a"]);
		ng("x a @'\nb", ["x", "a", "b"]);
		ok("x a@'b c'", ["x", "a@b c"]);
		ok("x a --% b \"c d\" 'e' `f; g & h > i", ["x", "a", "b", `"c`, `d"`, "'e'", "`f;", "g", "&", "h", ">", "i"]);
		ok(`x --% {"a":"b c"}`, ["x", `{"a":"b`, `c"}`]);
		ok(`x --% a\"b`, ["x", `a\"b`]);
		ok("x a --%", ["x", "a", ""]);
		ng("x --% a | b", ["x", "a"]);
		ok(`x --% "a | b" c`, ["x", `"a`, "|", `b"`, "c"]);
		ng("x --% a && b", ["x", "a"]);
		ok("x --%a b--%", ["x", "--%a", "b--%"]);
		ok("x `--% 'a b'", ["x", "'a", "b'"]);
		ok(`x --%,a "b c"`, ["x", ",a", `"b`, `c"`]);
		ok("x a --%''", ["x", "a", ""]);
		ok("x a --%'',b", ["x", "a", ",b"]);
		ok("x a --%''b c", ["x", "a", "--%b", "c"]);
		ok("x -x:--% 'a b'", ["x", "a", "b"]);
		ok("x '--%' 'a b' c", ["x", "a", "b", "c"]);
	}
}

// PowerShell 7 が解釈した値
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsPowershellCore(a, CommandLineParseTarget.shell)))
	{
		ok(`curl.exe -d '{"a": "b c"}'`, ["curl.exe", "-d", `{"a": "b c"}`]);
		ok(`curl.exe -d '{\"a\":\"b\"}'`, ["curl.exe", "-d", `{\"a\":\"b\"}`]);
		ok(`x a '' "b c"`, ["x", "a", "", "b c"]);
		ok(`x 'a b\'`, ["x", `a b\`]);
		ok(`x -x:'a "b"'`, ["x", `-x:a "b"`]);
		ok("x a, b", ["x", "a,", "b"]);
		ok("x a,b", ["x", "a,b"]);
		ok("x a , b", ["x", "a", ",", "b"]);
		ok("x a ,b", ["x", "a", ",b"]);
		ok(`x 'a b', "c d"`, ["x", "a b,", "c d"]);
		ok("x -a b, c", ["x", "-a", "b,", "c"]);
		ok(`x -a "b," "c"`, ["x", "-a", "b,", "c"]);
		ok(`x "a b",c,''`, ["x", "a b,c,"]);
		ok("x 'a,b',c", ["x", "a,b,c"]);
		ok("x -x:a,b", ["x", "-x:a,b"]);
		ok(`x a --% b "c d" 'e'`, ["x", "a", "--%", `b "c d" 'e'`]);
		ok("x a --%", ["x", "a", "--%", ""]);
		ok("x '--%' 'a b'", ["x", "--%", "a b"]);
		ok("x `e $a=b", ["x", "\x1B", "$a", "=b"]);
		ng(`x a "b" | c`, ["x", "a", "b"]);
	}
}

// $(...) の中の引用符・エスケープ・入れ子
@safe unittest
{
	with (CommandLineParseChecker(a => parseCommandLineArgumentsShell(a)))
	{
		ok(`x $(a "b\")" c) d`, ["x", `$(a "b\")" c)`, "d"]);
		ng(`x "$(a "b\`, ["x", `$(a "b\`]);
	}
	with (CommandLineParseChecker(a => parseCommandLineArgumentsPowershellCore(a)))
	{
		ok("x $(a \"b`\")$(c)\") -b", ["x", "$(a \"b`\")$(c)\")", "-b"]);
		ng(`x $(a "b`, ["x", `$(a "b`]);
		ng(`x $(a "$(b`, ["x", `$(a "$(b`]);
		ng("x $(a 'b", ["x", "$(a 'b"]);
		ng("x a \"b`u{z}\"", ["x", "a", "b"]);
		ng("x a @\"\nb`u{z}\n\"@", ["x", "a", "b"]);
	}
}

// PowerShell の配列と -名前: の、値がない場合と改行を含む場合
@safe unittest
{
	static foreach (parse; AliasSeq!(parseCommandLineArgumentsWindowsPowershell, parseCommandLineArgumentsPowershellCore))
	{
		with (CommandLineParseChecker(a => parse(a)))
		{
			ng("x a -b,c", ["x", "a", "-b"]);
			ng("x a -b ,c", ["x", "a", "-b"]);
			ng("x a ,,b", ["x", "a"]);
			ng("x a,;", ["x", "a"]);
			ng("x a -b:;", ["x", "a", "-b:"]);
			ok("x a\n\u3000\n ", ["x", "a"]);
			ok("`\n x a\n`\n", ["x", "a"]);
			ok("x @' \t\na\n'@", ["x", "a"]);
			ok("x 'a b', \r\n\t'c d'", ["x", "a b", "c d"]);
		}
		with (CommandLineParseChecker(a => parse(a, CommandLineParseTarget.shell)))
		{
			ok("x -a: b , c", ["x", "-a:", "b", ",", "c"]);
			ok("x -a:b, 'c d' ,e", ["x", "-a:b,", "c d", ",e"]);
			ng("x a, b -c:", ["x", "a,", "b", "-c:"]);
			ng("x a, b,", ["x", "a,", "b"]);
		}
	}
	// 途中に引用符などを含んでいても、値が --% になった引数の後ろは解釈されない
	with (CommandLineParseChecker(a => parseCommandLineArgumentsPowershellCore(a)))
	{
		ok("x a --%''", ["x", "a", ""]);
		ok("x a `--%", ["x", "a", ""]);
		ok("x a --%''\n", ["x", "a", ""]);
		ok("x a --%'',b", ["x", "a", ",b"]);
		ok("x a --%'';", ["x", "a", ";"]);
		ok("x a `--%, b 'c d'", ["x", "a", ",", "b", "'c", "d'"]);
		ok("x a --%''#b", ["x", "a", "--%#b"]);
		ng("x a --%''|b", ["x", "a", ""]);
	}
}

// 引数の配列からの組み立て。表せないものは null とする
@safe unittest
{
	static void check(string[] args, string win32, string cmd, string ps5, string ps7, string sh, string bash,
	                  size_t line = __LINE__)
	{
		import std.exception: ifThrown;
		import std.format: format;
		string[] actual = [
			buildCommandLineStringWin32Api(args).ifThrown!Exception(null),
			buildCommandLineStringCmd(args).ifThrown!Exception(null),
			buildCommandLineStringWindowsPowershell(args).ifThrown!Exception(null),
			buildCommandLineStringPowershellCore(args).ifThrown!Exception(null),
			buildCommandLineStringShell(args).ifThrown!Exception(null),
			buildCommandLineStringBash(args).ifThrown!Exception(null)];
		assert(actual == [win32, cmd, ps5, ps7, sh, bash], format!"L%s: %s"(line, actual));
	}
	check([], "", "", "", "", "", "");
	check(["a b"], `"a b"`, `"a b"`, "& 'a b'", "& 'a b'", "'a b'", "'a b'");
	check([""], `""`, `""`, "& ''", "& ''", "''", "''");
	check(["x", "a\0b"], null, null, null, null, null, null);
	check(["x", "a\rb"], "x \"a\rb\"", null, "x \"a`rb\"", "x \"a`rb\"", "x 'a\rb'", `x $'a\rb'`);
	check(["x", "\x01\x7F1"], "x \"\x01\x7F1\"", "x \"\x01\x7F1\"", "x \"\x01\x7F1\"", "x \"\x01\x7F1\"",
		"x '\x01\x7F1'", `x $'\001\1771'`);
	check(["x", "\u2019\u201D"], "x \u2019\u201D", "x \"\u2019\u201D\"",
		"x '\u2019\u2019\u201D'", "x '\u2019\u2019\u201D'",
		"x '\u2019\u201D'", "x '\u2019\u201D'");
	check(["x", "$`\n\u201D"], "x \"$`\n\u201D\"", "x ^\"$`^\n\n\u201D^\"", "x \"`$```n`\u201D\"", "x \"`$```n`\u201D\"",
		"x '$`\n\u201D'", "x $'$`\\n\u201D'");
	// 引用符の内外のどちらにも空白以外の区切りがあると、5.1 では値を分けても表せない
	check(["x", "a\"\tb"], "x \"a\\\"\tb\"", "x ^\"a\\^\"\tb^\"", null, "x \"a`\"`tb\"", "x 'a\"\tb'", `x $'a"\tb'`);
	check(["x", "a", "b c", ""],
		`x a "b c" ""`,
		`x a "b c" ""`,
		`x a 'b c' '""'`,
		"x a 'b c' ''",
		"x a 'b c' ''",
		"x a 'b c' ''");
	check([`C:\Program Files\a.exe`, `C:\my dir\`],
		`"C:\Program Files\a.exe" "C:\my dir\\"`,
		`"C:\Program Files\a.exe" "C:\my dir\\"`,
		`& 'C:\Program Files\a.exe' 'C:\my dir\\'`,
		`& 'C:\Program Files\a.exe' 'C:\my dir\'`,
		`'C:\Program Files\a.exe' 'C:\my dir\'`,
		`'C:\Program Files\a.exe' 'C:\my dir\'`);
	check(["curl", "-d", `{"a": "b c"}`],
		`curl -d "{\"a\": \"b c\"}"`,
		`curl -d ^"{\^"a\^": \^"b c\^"}^"`,
		`curl -d '{\"a\": \"b c\"}'`,
		`curl -d '{"a": "b c"}'`,
		`curl -d '{"a": "b c"}'`,
		`curl -d '{"a": "b c"}'`);
	check(["x", `a"b`],
		`x "a\"b"`,
		`x ^"a\^"b^"`,
		`x 'a\"b'`,
		`x 'a"b'`,
		`x 'a"b'`,
		`x 'a"b'`);
	check(["x", `a" b`],
		`x "a\" b"`,
		`x ^"a\^" b^"`,
		`x '"a\"' 'b"'`,
		`x 'a" b'`,
		`x 'a" b'`,
		`x 'a" b'`);
	check(["x", "it's"],
		"x it's",
		`x "it's"`,
		"x 'it''s'",
		"x 'it''s'",
		`x 'it'\''s'`,
		`x 'it'\''s'`);
	check(["x", "a\nb\tc"],
		"x \"a\nb\tc\"",
		"x ^\"a^\n\nb\tc^\"",
		"x \"a`nb`tc\"",
		"x \"a`nb`tc\"",
		"x 'a\nb\tc'",
		`x $'a\nb\tc'`);
	check(["x", "$HOME", "*.d", "~", "a;b", "a&b|c"],
		"x $HOME *.d ~ a;b a&b|c",
		`x "$HOME" "*.d" "~" "a;b" "a&b|c"`,
		"x '$HOME' '*.d' '~' 'a;b' 'a&b|c'",
		"x '$HOME' '*.d' '~' 'a;b' 'a&b|c'",
		"x '$HOME' '*.d' '~' 'a;b' 'a&b|c'",
		"x '$HOME' '*.d' '~' 'a;b' 'a&b|c'");
	check(["x", "%PATH%", "!a!", "a^b"],
		"x %PATH% !a! a^b",
		`x "%PATH%" "!a!" "a^b"`,
		"x '%PATH%' '!a!' 'a^b'",
		"x '%PATH%' '!a!' 'a^b'",
		"x %PATH% '!a!' 'a^b'",
		"x %PATH% '!a!' 'a^b'");
	check(["x", "-a.b", "#c", "{d}", "e,f"],
		"x -a.b #c {d} e,f",
		`x -a.b "#c" "{d}" "e,f"`,
		"x '-a.b' '#c' '{d}' 'e,f'",
		"x '-a.b' '#c' '{d}' 'e,f'",
		"x -a.b '#c' '{d}' e,f",
		"x -a.b '#c' '{d}' e,f");
	check(["x", `a\`, `a\b`, `a\"b`],
		`x a\ a\b "a\\\"b"`,
		`x a\ a\b ^"a\\\^"b^"`,
		`x a\ a\b 'a\\\"b'`,
		`x a\ a\b 'a\"b'`,
		`x 'a\' 'a\b' 'a\"b'`,
		`x 'a\' 'a\b' 'a\"b'`);
	check(["x", "--%"],
		"x --%",
		`x "--%"`,
		`x '"--%"'`,
		null,
		"x --%",
		"x --%");
	check([`a"b`, "c"],
		null,
		null,
		`& 'a"b' c`,
		`& 'a"b' c`,
		`'a"b' c`,
		`'a"b' c`);
}

// 組み立てた文字列を分割すると、元の引数に戻る
@safe unittest
{
	import std.exception: ifThrown;
	static immutable symbols = ["a", " ", `"`, "'", `\`, "$", "`", "^", ",", "-", "\n", "\t", "\u2019"];
	static foreach (name; AliasSeq!("Win32Api", "MsCrt", "Cmd", "WindowsPowershell", "PowershellCore", "Shell", "Bash"))
	{{
		alias build = mixin("buildCommandLineString" ~ name);
		alias parse = mixin("parseCommandLineArguments" ~ name);
		size_t failed;
		foreach (idx; 0 .. symbols.length ^^ 3)
		{
			const a = symbols[idx % $];
			const b = symbols[idx / symbols.length % $];
			const c = symbols[idx / symbols.length ^^ 2];
			const args = ["x", a ~ b ~ c, b ~ a, c];
			const line = build(args).ifThrown!Exception(null);
			if (line is null)
			{
				failed++;
				continue;
			}
			assert(parse(line) == args, name ~ ": " ~ line);
		}
		// 表せない組み合わせがあるのは、Windows PowerShell だけ
		assert((failed != 0) == (name == "WindowsPowershell"));
	}}
}

// 不正な UTF-8 も、元のバイト列のまま扱う
@safe unittest
{
	static foreach (name; AliasSeq!("Win32Api", "MsCrt", "Cmd", "WindowsPowershell", "PowershellCore", "Shell", "Bash"))
	{{
		const args = ["x", "\xFF a", "\xE3\x81"];
		const line = mixin("buildCommandLineString" ~ name)(args);
		assert(mixin("parseCommandLineArguments" ~ name)(line) == args);
	}}
}

// 実行環境の API に依存しないため、コンパイル時にも実行できる
@safe unittest
{
	static foreach (name; AliasSeq!("Win32Api", "MsCrt", "Cmd", "WindowsPowershell", "PowershellCore", "Shell", "Bash"))
	{
		static assert(mixin("parseCommandLineArguments" ~ name)(
			mixin("buildCommandLineString" ~ name)(["x", "a b", `c"d`, "e"])) == ["x", "a b", `c"d`, "e"]);
	}
}

// 別名の対応
@safe unittest
{
	static assert(__traits(isSame, parseCommandLineArgumentsWindows, parseCommandLineArgumentsWin32Api));
	static assert(__traits(isSame, parseCommandLineArgumentsPowershell, parseCommandLineArgumentsPowershellCore));
	static assert(__traits(isSame, parseCommandLineArgumentsPwsh, parseCommandLineArgumentsPowershellCore));
	static assert(__traits(isSame, parseCommandLineArgumentsPosix, parseCommandLineArgumentsBash));
	static assert(__traits(isSame, parseCommandLineArguments, parseCommandLineArgumentsPosix));
	static assert(__traits(isSame, buildCommandLineStringWindows, buildCommandLineStringWin32Api));
	static assert(__traits(isSame, buildCommandLineStringMsCrt, buildCommandLineStringWin32Api));
	static assert(__traits(isSame, buildCommandLineStringPowershell, buildCommandLineStringPowershellCore));
	static assert(__traits(isSame, buildCommandLineStringPwsh, buildCommandLineStringPowershellCore));
	static assert(__traits(isSame, buildCommandLineStringPosix, buildCommandLineStringBash));
	static assert(__traits(isSame, buildCommandLineString, buildCommandLineStringPosix));
}

// 実際の CommandLineToArgvW と結果が一致する
version (Windows) @system unittest
{
	import core.sys.windows.shellapi: CommandLineToArgvW;
	import core.sys.windows.winbase: LocalFree;
	import std.conv: to;
	import std.utf: toUTF16z;
	
	static string[] parseByApi(string src)
	{
		int cnt;
		auto args = CommandLineToArgvW(src.toUTF16z, &cnt);
		assert(args !is null);
		scope (exit)
			LocalFree(args);
		return args[0 .. cnt].map!(a => a.to!string).array;
	}
	
	enum symbols = `a "\` ~ "\t";
	char[6] buf;
	foreach (len; 1 .. buf.length + 1)
	{
		foreach (idx; 0 .. symbols.length ^^ len)
		{
			size_t rest = idx;
			foreach (ref c; buf[0 .. len])
			{
				c = symbols[rest % $];
				rest /= symbols.length;
			}
			const src = buf[0 .. len].idup;
			assert(parseCommandLineArgumentsWin32Api(src) == parseByApi(src), src);
			assert(parseCommandLineArgumentsWin32Api("x " ~ src) == parseByApi("x " ~ src), src);
		}
	}
}

/*******************************************************************************
 * JSONValueのヘルパー、シリアライズ・デシリアライズ
 */
module voile.json;

import std.json, std.traits, std.meta, std.conv, std.array;
import std.typecons: Rebindable;
import std.sumtype: SumType, isSumType;
import std.typecons: Tuple;
import voile.misc: assumePure, decodeBase64URL;
import voile.munion;
import voile.attr;


// 参照先をシリアライズできるポインタかどうか
private enum isDataPointer(T) = isPointer!T
	&& !is(Unqual!(PointerTarget!T) == void) && !is(PointerTarget!T == function);

// 参照がnullの場合は、メンバーも変換メソッドも使用できないため、事前に確かめる
private bool isNullRef(T)(const auto ref T x)
{
	static if (is(T == class) || is(T == interface) || isPointer!T)
		return x is null;
	else
		return false;
}

private JSONValue jsonOrNull(T)(auto ref T x)
{
	return isNullRef(x) ? JSONValue(null) : x.json;
}


/*******************************************************************************
 * JSONValueデータを得る
 */
JSONValue json(T)(const auto ref T[] x) @property
if (isSomeString!(T[]))
{
	return JSONValue(to!string(x));
}
///
@system unittest
{
	dstring dstr = "あいうえお";
	wstring wstr = "かきくけこ";
	string  str  = "さしすせそ";
	auto dstrjson = dstr.json;
	auto wstrjson = wstr.json;
	auto strjson  = str.json;
	assert(dstrjson.type == JSONType.string);
	assert(wstrjson.type == JSONType.string);
	assert(strjson.type  == JSONType.string);
	assert(dstrjson.str == "あいうえお");
	assert(wstrjson.str == "かきくけこ");
	assert(strjson.str  == "さしすせそ");
}


/// ditto
JSONValue json(T)(const auto ref T x) @property
if ((isIntegral!T && !is(T == enum))
 || isFloatingPoint!T
 || is(Unqual!T == bool))
{
	return JSONValue(x);
}
///
@system unittest
{
	bool bt = true;
	bool bf;
	auto btjson = bt.json;
	auto bfjson = bf.json;
	assert(btjson.type == JSONType.true_);
	assert(bfjson.type == JSONType.false_);
}
///
@system unittest
{
	import std.typetuple;
	foreach (T; TypeTuple!(ubyte, byte, ushort, short, uint, int, ulong, long))
	{
		T x = 123;
		auto xjson = x.json;
		static if (isUnsigned!T)
		{
			assert(xjson.type == JSONType.uinteger);
			assert(xjson.uinteger == 123);
		}
		else
		{
			assert(xjson.type == JSONType.integer);
			assert(xjson.integer == 123);
		}
	}
	foreach (T; TypeTuple!(float, double, real))
	{
		T x = 0.125;
		auto xjson = x.json;
		assert(xjson.type == JSONType.float_);
		assert(xjson.floating == 0.125);
	}
}

/// ditto
JSONValue json(T)(const auto ref T x) @property
if (is(T == enum))
{
	return JSONValue(x.to!string());
}
///
@system unittest
{
	enum EnumType
	{
		a, b, c
	}
	auto a = EnumType.a;
	auto ajson = a.json;
	assert(ajson.type == JSONType.string);
	assert(ajson.str == "a");
}

/// ditto
JSONValue json(T)(const auto ref T[] ary) @property
if (!isSomeString!(T[]) && isArray!(T[]))
{
	auto app = appender!(JSONValue[])();
	JSONValue v;
	foreach (x; ary)
	{
		app.put(jsonOrNull(x));
	}
	v.array = app.data;
	return v;
}
///
@system unittest
{
	auto ary = [1,2,3];
	auto aryjson = ary.json;
	assert(aryjson.type == JSONType.array);
	assert(aryjson[0].type == JSONType.integer);
	assert(aryjson[1].type == JSONType.integer);
	assert(aryjson[2].type == JSONType.integer);
	assert(aryjson[0].integer == 1);
	assert(aryjson[1].integer == 2);
	assert(aryjson[2].integer == 3);
}
///
@system unittest
{
	auto ary = ["ab","cd","ef"];
	auto aryjson = ary.json;
	assert(aryjson.type == JSONType.array);
	assert(aryjson[0].type == JSONType.string);
	assert(aryjson[1].type == JSONType.string);
	assert(aryjson[2].type == JSONType.string);
	assert(aryjson[0].str == "ab");
	assert(aryjson[1].str == "cd");
	assert(aryjson[2].str == "ef");
}

///
@system unittest
{
	struct A
	{
		int a = 123;
		JSONValue json() const @property
		{
			return JSONValue(["a": JSONValue(a)]);
		}
		void json(JSONValue v) @property
		{
			a = v.getValue("a", 123);
		}
	}
	auto ary = [A(1),A(2),A(3)];
	auto aryjson = ary.json;
	assert(aryjson.type == JSONType.array);
	assert(aryjson[0].type == JSONType.object);
	assert(aryjson[1].type == JSONType.object);
	assert(aryjson[2].type == JSONType.object);
	assert(aryjson[0]["a"].type == JSONType.integer);
	assert(aryjson[1]["a"].type == JSONType.integer);
	assert(aryjson[2]["a"].type == JSONType.integer);
	assert(aryjson[0]["a"].integer == 1);
	assert(aryjson[1]["a"].integer == 2);
	assert(aryjson[2]["a"].integer == 3);
}

/// ditto
JSONValue json(Value, Key)(const auto ref Value[Key] aa) @property
if (isSomeString!Key && is(typeof({auto v = Value.init.json;})))
{
	auto ret = JSONValue((JSONValue[string]).init);
	static if (is(Key: const string))
	{
		foreach (key, val; aa)
			ret.object[key] = jsonOrNull(val);
	}
	else
	{
		foreach (key, val; aa)
			v.object[key.to!string] = val.json;
	}
	return ret;
}
///
@system unittest
{
	int[string] val;
	val["xxx"] = 10;
	auto jv = val.json;
	assert(jv["xxx"].integer == 10);
}


/// ditto
JSONValue json(JV)(const auto ref JV v) @property
	if (is(JV: const JSONValue))
{
	return cast(JSONValue)v;
}


private void _setValue(T)(ref JSONValue v, ref string name, ref T val)
	if (is(typeof(val.json)))
{
	if (v.type != JSONType.object || !v.object)
	{
		v = [name: jsonOrNull(val)];
	}
	else
	{
		auto x = v.object;
		x[name] = jsonOrNull(val);
		v = x;
	}
}


/*******************************************************************************
 * JSONValueデータの操作
 */
void setValue(T)(ref JSONValue v, string name, T val) pure nothrow @trusted
{
	try
	{
		assumePure!(_setValue!T)(v, name, val);
	}
	catch (Throwable)
	{
	}
}

///
@system unittest
{
	JSONValue json;
	json.setValue("dat", 123);
	assert(json.type == JSONType.object);
	assert("dat" in json.object);
	assert(json["dat"].type == JSONType.integer);
	assert(json["dat"].integer == 123);
}



///
@system unittest
{
	enum Type
	{
		foo, bar,
	}
	JSONValue json;
	json.setValue("type", Type.foo);
	assert(json.type == JSONType.object);
	assert("type" in json.object);
	assert(json["type"].type == JSONType.string);
	assert(json["type"].str == "foo");
}

///
@system unittest
{
	struct A
	{
		int a = 123;
		JSONValue json() const @property
		{
			JSONValue v;
			v.setValue("a", a);
			return v;
		}
	}
	A a;
	a.a = 321;
	JSONValue json;
	json.setValue("a", a);
}


///
@system unittest
{
	JSONValue json;
	json.setValue("test", "あいうえお");
	static assert(is(typeof(json.getValue("test", "かきくけこ"d)) == dstring));
	static assert(is(typeof(json.getValue("test", "かきくけこ"w)) == wstring));
	static assert(is(typeof(json.getValue("test", "かきくけこ"c)) == string));
	assert(json.getValue("test", "かきくけこ"d) == "あいうえお"d);
	assert(json.getValue("test", "かきくけこ"w) == "あいうえお"w);
	assert(json.getValue("test", "かきくけこ"c) == "あいうえお"c);
	assert(json.getValue("hoge", "かきくけこ"c) == "かきくけこ"c);
}


///
bool fromJson(T)(in JSONValue src, ref T dst)
if (isSomeString!T)
{
	if (src.type == JSONType.string)
	{
		static if (is(T: string))
		{
			dst = src.str;
		}
		else
		{
			dst = to!T(src.str);
		}
		return true;
	}
	return false;
}
///
@system unittest
{
	auto jv = JSONValue("xxx");
	string dst;
	auto res = fromJson(jv, dst);
	assert(res);
	assert(dst == "xxx");
}


/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
	if (isIntegral!T && !is(T == enum))
{
	if (src.type == JSONType.integer)
	{
		dst = cast(T)src.integer;
		return true;
	}
	else if (src.type == JSONType.uinteger)
	{
		dst = cast(T)src.uinteger;
		return true;
	}
	return false;
}
///
@system unittest
{
	auto jv = JSONValue(10);
	int dst;
	auto res = fromJson(jv, dst);
	assert(res);
	assert(dst == 10);
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
	if (isFloatingPoint!T)
{
	switch (src.type)
	{
	case JSONType.float_:
		dst = cast(T)src.floating;
		return true;
	case JSONType.integer:
		dst = cast(T)src.integer;
		return true;
	case JSONType.uinteger:
		dst = cast(T)src.uinteger;
		return true;
	default:
		return false;
	}
}
///
@system unittest
{
	import std.math: isClose;
	auto jv = JSONValue(10.0);
	double dst;
	auto res = fromJson(jv, dst);
	assert(res);
	assert(dst.isClose(10.0));
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
if (is(T == struct)
 && !is(Unqual!T: JSONValue)
 && !isManagedUnion!T)
{
	static if (__traits(compiles, { dst.json = src; }))
	{
		dst.json = src;
	}
	else static foreach (memberIdx, member; T.tupleof)
	{{
		static if (!hasIgnore!member)
		{
			static if (hasName!member)
			{
				enum fieldName = getName!member;
			}
			else
			{
				enum fieldName = __traits(identifier, member);
			}
			static if (hasConvBy!member)
			{
				static if (hasEssential!member)
				{
					dst.tupleof[memberIdx] = convFrom!(member, JSONValue)(src[fieldName]);
				}
				else
				{
					if (auto pJsonValue = fieldName in src)
					{
						try
							dst.tupleof[memberIdx] = convFrom!(member, JSONValue)(*pJsonValue);
						catch (Exception e)
						{
							/* ignore */
						}
					}
				}
			}
			else static if (__traits(compiles, fromJson(src[fieldName], dst.tupleof[memberIdx])))
			{
				static if (hasEssential!member)
				{
					if (!fromJson(src[fieldName], dst.tupleof[memberIdx]))
						return false;
				}
				else
				{
					import std.algorithm: move;
					auto tmp = src.getValue(fieldName, dst.tupleof[memberIdx]);
					move(tmp, dst.tupleof[memberIdx]);
				}
			}
			else
			{
				return false;
			}
		}
	}}
	return true;
}
///
@system unittest
{
	auto jv = JSONValue(["x": 10, "y": 20]);
	static struct Point{ int x, y; }
	Point pt;
	auto res = fromJson(jv, pt);
	assert(res);
	assert(pt.x == 10);
	assert(pt.y == 20);
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
if (is(T == class))
{
	if (src.type == JSONType.object)
	{
		if (!dst)
			dst = new T;
		dst.json = src;
		return true;
	}
	return false;
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
	if (is(T == enum))
{
	if (src.type == JSONType.string)
	{
		dst = to!T(src.str);
		return true;
	}
	return false;
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
	if (is(T == bool))
{
	if (src.type == JSONType.true_)
	{
		dst = true;
		return true;
	}
	else if (src.type == JSONType.false_)
	{
		dst = false;
		return true;
	}
	return false;
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
	if (!isSomeString!(T) && isDynamicArray!(T))
{
	alias E = ForeachType!T;
	if (src.type == JSONType.array)
	{
		dst = (dst.length >= src.array.length) ? dst[0..src.array.length]: new E[src.array.length];
		foreach (ref i, ref e; src.array)
		{
			if (!fromJson(e, dst[i]))
				return false;
		}
		return true;
	}
	return false;
}

/// ditto
bool fromJson(Value, Key)(in JSONValue src, ref Value[Key] dst)
	if (isSomeString!Key && is(typeof({ JSONValue val; cast(void)fromJson(val, dst[Key.init]); })))
{
	if (src.type == JSONType.object)
	{
		foreach (key, ref val; src.object)
		{
			static if (is(Key: const string))
			{
				Value tmp;
				if (!fromJson(val, tmp))
					return false;
				dst[key] = tmp;
			}
			else
			{
				Value tmp;
				if (!fromJson(val, tmp))
					return false;
				dst[to!Key(key)] = tmp;
			}
		}
		return true;
	}
	return false;
}

/// ditto
bool fromJson(T)(in JSONValue src, ref T dst)
	if (is(Unqual!T == JSONValue))
{
	dst = src;
	return true;
}


private T _getValue(T)(in JSONValue v, string name, lazy scope T defaultVal = T.init)
{
	if (auto x = name in v.object)
	{
		static if (is(T == struct)
		        && !is(Unqual!T: JSONValue)
		        && __traits(compiles, lvalueOf!T.json(rvalueOf!JSONValue)))
		{
			auto ret = T.init;
			ret.json = *x;
			return ret;
		}
		else static if (is(T == class))
		{
			auto ret = new T;
			ret.json = *x;
			return ret;
		}
		else static if (!isSomeString!(T) && isDynamicArray!(T))
		{
			Unqual!(ForeachType!T)[] tmp;
			return fromJson(*x, tmp) ? cast(T)tmp : defaultVal;
		}
		else
		{
			T tmp;
			return fromJson(*x, tmp) ? tmp : defaultVal;
		}
	}
	return defaultVal;
}

///
T getValue(T)(in JSONValue v, string name, lazy scope T defaultVal = T.init) nothrow pure @trusted
{
	try
	{
		return assumePure(&_getValue!(Unqual!T))(v, name, defaultVal);
	}
	catch(Throwable)
	{
	}
	try
	{
		return defaultVal;
	}
	catch (Throwable)
	{
	}
	return T.init;
}


///
@system unittest
{
	JSONValue json;
	json.setValue("test", 123);
	static assert(is(typeof(json.getValue("test", 654UL)) == ulong));
	static assert(is(typeof(json.getValue("test", 654U)) == uint));
	static assert(is(typeof(json.getValue("test", cast(byte)12)) == byte));
	assert(json.getValue("test", 654UL) == 123);
	assert(json.getValue("test", 654U) == 123);
	assert(json.getValue("test", cast(byte)12) == 123);
	assert(json.getValue("hoge", cast(byte)12) == 12);
}


///
@system unittest
{
	JSONValue json;
	json.setValue("test", 0.125);
	static assert(is(typeof(json.getValue("test", 0.25f)) == float));
	static assert(is(typeof(json.getValue("test", 0.25)) == double));
	static assert(is(typeof(json.getValue("test", 0.25L)) == real));
	assert(json.getValue("test", 0.25f) == 0.125f);
	assert(json.getValue("test", 0.25) == 0.125);
	assert(json.getValue("test", 0.25L) == 0.125L);
	assert(json.getValue("hoge", 0.25L) == 0.25L);
}


///
@system unittest
{
	struct A
	{
		int a = 123;
		JSONValue json() const @property
		{
			JSONValue v;
			v.setValue("a", a);
			return v;
		}
		void json(JSONValue v) @property
		{
			a = v.getValue("a", 123);
		}
	}
	A a;
	a.a = 321;
	JSONValue json;
	json.setValue("a", a);
	static assert(is(typeof(json.getValue("a", A(456))) == A));
	assert(json.getValue("a", A(456)).a == 321);
	assert(json.getValue("b", A(456)).a == 456);
}


///
@system unittest
{
	static class A
	{
		int a = 123;
		JSONValue json() const @property
		{
			JSONValue v;
			v.setValue("a", a);
			return v;
		}
		void json(JSONValue v) @property
		{
			a = v.getValue("a", 123);
		}
	}
	auto a = new A;
	a.a = 321;
	JSONValue json;
	json.setValue("a", a);
	static assert(is(typeof(json.getValue!A("a")) == A));
	assert(json.getValue!A("a").a == 321);
	assert(json.getValue!A("b") is null);
}


///
@system unittest
{
	enum Type
	{
		foo, bar
	}
	JSONValue json;
	json.setValue("a", Type.bar);
	static assert(is(typeof(json.getValue("a", Type.foo)) == Type));
	assert(json.getValue("a", Type.foo) == Type.bar);
	assert(json.getValue("b", Type.foo) == Type.foo);
}


///
@system unittest
{
	JSONValue json;
	json.setValue("t", true);
	json.setValue("f", false);
	static assert(is(typeof(json.getValue("t", true)) == bool));
	static assert(is(typeof(json.getValue("f", false)) == bool));
	assert(json.getValue("t", true) == true);
	assert(json.getValue("f", true) == false);
	assert(json.getValue("t", false) == true);
	assert(json.getValue("f", false) == false);
	assert(json.getValue("x", true) == true);
	assert(json.getValue("x", false) == false);
}


///
@system unittest
{
	JSONValue json;
	json.setValue("test1", [1,2,3]);
	auto x = json.getValue("test1", [2,3,4]);
	
	static assert(is(typeof(json.getValue("test1", [2,3,4])) == int[]));
	assert(json.getValue("test1", [2,3,4]) == [1,2,3]);
	assert(json.getValue("test1x", [2,3,4]) == [2,3,4]);
	
	json.setValue("test2", [0.5,0.25,0.125]);
	static assert(is(typeof(json.getValue("test2", [0.5,0.5,0.5])) == double[]));
	assert(json.getValue("test2", [0.5,0.5,0.5]) == [0.5,0.25,0.125]);
	assert(json.getValue("test2x", [0.5,0.5,0.5]) == [0.5,0.5,0.5]);
	
	json.setValue("test3", ["ab","cd","ef"]);
	static assert(is(typeof(json.getValue("test3", ["あい","うえ","おか"])) == string[]));
	assert(json.getValue("test3", ["あい","うえ","おか"]) == ["ab","cd","ef"]);
	assert(json.getValue("test3x", ["あい","うえ","おか"]) == ["あい","うえ","おか"]);
	
	json.setValue("test4", [true, false, true]);
	static assert(is(typeof(json.getValue("test4", [false, true, true])) == bool[]));
	assert(json.getValue("test4", [false, true, true]) == [true, false, true]);
	assert(json.getValue("test4x", [false, true, true]) == [false, true, true]);
}


///
@system unittest
{
	static struct A
	{
		int a = 123;
		JSONValue json() const @property
		{
			JSONValue v;
			v.setValue("a", a);
			return v;
		}
		void json(JSONValue v) @property
		{
			assert(v.type == JSONType.object);
			a = v.getValue("a", 123);
		}
	}
	auto a = [A(1),A(2),A(3)];
	JSONValue json;
	json.setValue("a", a);
	static assert(is(typeof(json.getValue("a", [A(4),A(5),A(6)])) == A[]));
	assert(json.getValue("a", [A(4),A(5),A(6)]) == [A(1),A(2),A(3)]);
	assert(json.getValue("b", [A(4),A(5),A(6)]) == [A(4),A(5),A(6)]);
}



///
alias JSONValueArray  = Rebindable!(const(JSONValue[]));
///
alias JSONValueObject = Rebindable!(const(JSONValue[string]));

/*******************************************************************************
 * 
 */
bool getArray(JSONValue json, string name, ref JSONValueArray ary)
{
	if (json.type != JSONType.object)
		return false;
	if (auto p = name in json)
	{
		if (p.type != JSONType.array)
			return false;
		ary = p.array;
		return true;
	}
	return false;
}

/*******************************************************************************
 * 
 */
bool getObject(JSONValue json, string name, ref JSONValueObject object)
{
	if (json.type != JSONType.object)
		return false;
	if (auto p = name in json)
	{
		if (p.type != JSONType.object)
			return false;
		object = p.object;
		return true;
	}
	return false;
}

///
struct AttrConverter(T)
{
	///
	T function(in JSONValue v) from;
	///
	JSONValue function(in T v) to;
}

/*******************************************************************************
 * Attribute converting method
 */
AttrConverter!T converter(T)(T function(in JSONValue) from, JSONValue function(in T) to)
{
	return AttrConverter!T(from, to);
}




private enum isJSONizableRaw(T) = is(typeof({
	T val;
	JSONValue jv= val.json;
	cast(void)fromJson(jv, val);
}));


//
private template uniqueKey(MU, string name, uint num = 0)
if (isManagedUnion!MU)
{
	enum string candidate = num == 0 ? name : text(name, num);
	
	static if (anySatisfy!(ApplyRight!(hasMember, candidate), EnumMemberTypes!MU))
	{
		enum string uniqueKey = uniqueKey!(MU, name, num+1);
	}
	else
	{
		enum string uniqueKey = candidate;
	}
}
//
private template uniqueKey(ST, string name, uint num = 0)
if (isSumType!ST)
{
	enum string candidate = num == 0 ? name : text(name, num);
	
	static if (anySatisfy!(ApplyRight!(hasMember, candidate), ST.Types))
	{
		enum string uniqueKey = uniqueKey!(ST, name, num+1);
	}
	else
	{
		enum string uniqueKey = candidate;
	}
}

@system unittest
{
	struct A{ int a; int b; }
	struct B{ int c; int c1; }
	static assert(uniqueKey!(TypeEnum!(A, B), "a") == "a1");
	static assert(uniqueKey!(TypeEnum!(A, B), "b") == "b1");
	static assert(uniqueKey!(TypeEnum!(A, B), "c") == "c2");
	static assert(uniqueKey!(TypeEnum!(A, B), "d") == "d");
}


private bool _isNotEq(string[] rhs, string[] lhs) @safe
{
	import std.algorithm: canFind;
	bool ret = true;
	foreach (k; rhs)
		ret &= lhs.canFind(k);
	return !ret;
}
@safe unittest
{
	assert(_isNotEq(["a", "b"], ["a", "c"]));
	assert(!_isNotEq(["a", "b"], ["a", "b"]));
	assert(!_isNotEq(["a", "b"], ["b", "a"]));
}
private bool _isUniq(string[] keyMembers, string[][] anotherKeyMembers) @safe
{
	bool ret = keyMembers.length > 0;
	foreach (keys; anotherKeyMembers)
		ret &= _isNotEq(keyMembers, keys);
	return ret;
}
@safe unittest
{
	assert(_isUniq(["a", "b"], [["a", "c"], ["a", "d"]]));
	assert(!_isUniq(["a", "b"], [["a", "b"], ["a", "d"]]));
	assert(!_isUniq(["a", "b"], [["b", "a"], ["a", "d"]]));
}
private bool _isAllUniq(string[][] keyMembers) @safe
{
	bool ret = keyMembers.length > 0;
	foreach (idx; 0..keyMembers.length)
		ret &= _isUniq(keyMembers[idx], keyMembers[idx+1..$]);
	return ret;
}
@safe unittest
{
	assert(_isAllUniq([["a", "b"], ["a", "c"], ["a", "d"]]));
	assert(!_isAllUniq([["a", "b"], ["a", "b"], ["a", "d"]]));
	assert(!_isAllUniq([["a", "b"], ["b", "a"], ["a", "d"]]));
	assert(!_isAllUniq([[], [], []]));
}


private enum _isKeyAllUnique(Types...) = ()
{
	string[][] members;
	static foreach (Type; Types)
		members ~= [getKeyMemberNames!Type];
	return _isAllUniq(members);
}();

@safe unittest
{
	struct A { @key int a; @key int b;      int c; }
	struct B { @key int a;      int b; @key int c; }
	struct C {      int a; @key int b; @key int c; }
	struct D { @key int a; @key int b; @key int c; }
	static assert(_isKeyAllUnique!(A, B));
	static assert(_isKeyAllUnique!(A, C));
	static assert(!_isKeyAllUnique!(A, D));
}


/+
// キーの数が同じで、キーの名称が同じで、キーの型が同じならそのキー名を返す
private template getKeys(Types...)
{
	
	enum string[][] allKeyMembers = ()
	{
		string[][] ret;
		static foreach (T; Types)
			ret ~= [getKeyMemberNames!T];
		return ret;
	}();
	
	enum bool isSameNames(string[] rhs, string[] lhs) = rhs == lhs;
	
	template getKeyMemberTypes(size_t i, string[] keyMembers)
	{
		alias getMemberType(string member) = typeof(__traits(getMember, MemberTypes[i], member));
		alias getKeyMemberTypes = staticMap!(getMemberType, aliasSeqOf!keyMembers);
	}
	
	static if (allKeyMembers.length == 0)
	{
		// キーがない
		alias getKeys = AliasSeq!();
	}
	else static if (Filter!(ApplyLeft!(isSameNames, allKeyMembers[0]),aliasSeqOf!allKeyMembers).length
	                != allKeyMembers.length)
	{
		// キーの数や名称が違う
		alias getKeys = AliasSeq!();
	}
	else static if (
		!() {
			// すべてのキーの型が同じか判定する
			bool ret = true;
			alias firstKeyMemberTypes = getKeyMemberTypes!(0, allKeyMembers[0]);
			static foreach (i, keyMembers; allKeyMembers)
			{{
				alias keyMemberTypes = getKeyMemberTypes!(i, keyMembers);
				static foreach (j; 0..keyMemberTypes.length)
					ret &= is(keyMemberTypes[j] == firstKeyMemberTypes[j]);
			}}
			return ret;
		}())
	{
		// キーの型が違う
		alias getKeys = AliasSeq!();
	}
	else
	{
		// キーの数も名称も型もすべて同じ
		alias getKeys = aliasSeqOf!(allKeyMembers[0]);
	}
}

@system unittest
{
	struct A{ @key int a; int b; }
	struct B{ @key int a; int c; }
	struct C{ int a; @key int b; @key int c; }
	struct D{ int a; @key int b; @key int c; }
	static assert(getKeys!(A, B) == AliasSeq!("a"));
	static assert(getKeys!(A, C).length == 0);
	static assert(getKeys!(C, D) == AliasSeq!("b", "c"));
}
+/

private struct Kind
{
	string key;
	JSONValue value;
}

///
auto kind(T)(string name, T value)
{
	import voile.attr: v = value;
	return v(Kind(name, JSONValue(value)));
}

/// ditto
auto kind(T)(T value)
{
	import voile.attr: v = value;
	return v(Kind("kind", JSONValue(value)));
}

private alias _getKinds(T, string uk, alias tag) = aliasSeqOf!(()
{
	Kind[] ret;
	static if (hasValue!(T, Kind))
	{
		ret = [getValues!(T, Kind)];
	}
	else static if (getKeyMemberNames!T.length > 0)
	{
		static foreach (member; getKeyMemberNames!T)
		{
			static foreach (val; getValues!(__traits(getMember, T, member)))
			{
				static if (hasName!(__traits(getMember, T, member)))
					ret ~= Kind(getName!(__traits(getMember, T, member)), JSONValue(val));
				else
					ret ~= Kind(member, JSONValue(val));
			}
		}
	}
	else
	{
		// UDAがない場合、type, kind, tagをさがす
		static if (is(typeof(T.type) : string))
			ret ~= Kind("type", JSONValue(T.stringof));
		else static if (is(typeof(T.kind) : string))
			ret ~= Kind("kind", JSONValue(T.stringof));
		else static if (is(typeof(T.tag) : typeof(tag)))
			ret ~= Kind("tag", JSONValue(tag));
	}
	if (ret.length == 0)
		ret ~= Kind(uk, JSONValue(tag));
	return ret;
}());



private JSONValue _serializeToJsonImpl(Types...)(in SumType!Types dat)
{
	import std.sumtype: match;
	return dat.match!( (_) {
		static if (hasValue!(typeof(_), Kind))
		{
			auto jv = _.serializeToJson();
			// キーを追加すると、nullがオブジェクトに変わってしまう
			if (isNullRef(_))
				return jv;
			static foreach (tag; getValues!(typeof(_), Kind))
				jv[tag.key] = tag.value;
			return jv;
		}
		else
		{
			return _.serializeToJson();
		}
	});
}

@system unittest
{
	alias MU = SumType!(int, string);
	MU dat = 10;
	auto mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.integer);
	assert(mujson.integer == 10);
	
	dat = "xxx";
	mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.string);
	assert(mujson.str == "xxx");
}

@system unittest
{
	struct A{ @key int a; int b; }
	struct B{ int a; @key int c; }
	
	SumType!(A, B) dat1 = A(1, 10);
	auto mujson1 = _serializeToJsonImpl(dat1);
	assert(mujson1.type == JSONType.object);
	assert(mujson1["a"].type == JSONType.integer);
	assert(mujson1["a"].integer == 1);
	assert(mujson1["b"].type == JSONType.integer);
	assert(mujson1["b"].integer == 10);
}

@system unittest
{
	@kind("$type", "a") struct A{ int a; int b; }
	@kind("$type", "b") struct B{ int a; int c; }
	SumType!(A, B) dat1 = A(1, 10);
	auto mujson1 = _serializeToJsonImpl(dat1);
	assert(mujson1.type == JSONType.object);
	assert(mujson1["a"].type == JSONType.integer);
	assert(mujson1["a"].integer == 1);
	assert(mujson1["b"].type == JSONType.integer);
	assert(mujson1["b"].integer == 10);
	assert(mujson1["$type"].type == JSONType.string);
	assert(mujson1["$type"].str == "a");
}


// - TypeEnumなら、まず型で 数値/文字列/配列/オブジェクト でそれぞれかぶりがないか検証する
//   - 数値にかぶりがある→無視して記録する。
//     デシリアライズの際には一番大きい数値型として復元する。
//   - 配列にかぶりがある→無視して記録する。
//     デシリアライズの際には配列要素の最初の型として復元する。
//     要素がない場合は最初の配列型として復元する。
//   - オブジェクトにかぶりがある→タグをつける
//     1. 型に@kind(name, value)をつけるまたは@kind(value)をつける
//        この場合JSONにnameで指定した名称のキーができる。省略した場合は"kind"のキーができる。
//        デシリアライズの際にはnameの値がvalueで指定した値かどうかを型の順に走査し、最初にヒットしたものに復元する。
//     2. すべてのオブジェクトで、メンバに@keyおよび@valueを付ける
//        すべての@keyで指定されたメンバの値が@valueと一致するかで判別する
//     3. すべてのオブジェクトで、メンバにsize, type, kind, tagのいずれかがある
//        - size: 型のサイズが値となって判別する
//        - type: 型名が値となって判別する
//        - kind: 型名が値となって判別する
//        - tag:  番号が値となって判別する
//     4. キー指定がないなら"_tag"というキー名に番号でタグをつける
private JSONValue _serializeToJsonImpl(Types...)(in TypeEnum!Types dat)
{
	alias MU = TypeEnum!Types;
	alias MemberObjs = Filter!(isAggregateType, EnumMemberTypes!MU);
	enum bool hasMultiObj = MemberObjs.length > 1;
	final switch (dat.tag)
	{
		static foreach (tag; memberTags!MU)
		{
		case tag:
			auto ret = dat.get!tag.serializeToJson();
			// キーを追加すると、nullがオブジェクトに変わってしまう
			if (isNullRef(dat.get!tag))
				return ret;
			static if (isAggregateType!(TypeFromTag!(MU, tag)) && hasMultiObj)
			{
				static foreach (kind; _getKinds!(TypeFromTag!(MU, tag), uniqueKey!(MU, "_tag"), tag))
				{{
					auto jv = kind.value;
					ret[kind.key] = jv;
				}}
			}
			return ret;
		}
	}
}

///
@system unittest
{
	alias MU = TypeEnum!(int, string);
	MU dat = 10;
	auto mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.integer);
	assert(mujson.integer == 10);
	
	dat = "xxx";
	mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.string);
	assert(mujson.str == "xxx");
}
///
@system unittest
{
	struct A{ @key @value!1 int a; int b; }
	struct B{ @key @value!2 int a; int c; }
	struct C{ int a; @key @value!"1" int b; @key @value!"1" int c; }
	struct D{ int a; @key @value!"1" int b; @key @value!"2" int c; }
	
	TypeEnum!(A, B) dat1 = A(0, 10);
	auto mujson1 = _serializeToJsonImpl(dat1);
	assert(mujson1.type == JSONType.object);
	assert(mujson1["a"].type == JSONType.integer);
	assert(mujson1["a"].integer == 1);
	assert(mujson1["b"].type == JSONType.integer);
	assert(mujson1["b"].integer == 10);
	
	TypeEnum!(C, D) dat2 = D(0, 10, 100);
	auto mujson2 = _serializeToJsonImpl(dat2);
	assert(mujson2.type == JSONType.object);
	assert(mujson2["a"].type == JSONType.integer);
	assert(mujson2["a"].integer == 0);
	assert(mujson2["b"].type == JSONType.string);
	assert(mujson2["b"].str == "1");
	assert(mujson2["c"].type == JSONType.string);
	assert(mujson2["c"].str == "2");
	
	@kind("tag", "a") struct E{ int a; int b; int c; }
	@kind("tag", "b") struct F{ int a; int b; int c; }
	TypeEnum!(E, F) dat3 = F(0, 10, 100);
	auto mujson3 = _serializeToJsonImpl(dat3);
	assert(mujson3.type == JSONType.object);
	assert(mujson3["tag"].type == JSONType.string);
	assert(mujson3["tag"].str == "b");
	assert(mujson3["a"].type == JSONType.integer);
	assert(mujson3["a"].integer == 0);
	assert(mujson3["b"].type == JSONType.integer);
	assert(mujson3["b"].integer == 10);
	assert(mujson3["c"].type == JSONType.integer);
	assert(mujson3["c"].integer == 100);
}

// - Taggedなら、{<タグ>: <データ>}のオブジェクトになる
private JSONValue _serializeToJsonImpl(U)(in Tagged!U dat) @property
{
	final switch (dat.tag)
	{
		static foreach (tag; memberTags!(Tagged!U))
		{
		case tag:
			return JSONValue([FieldNameTuple!U[tag]: dat.get!tag.serializeToJson()]);
		}
	}
}
///
@system unittest
{
	union U { int x; string str; }
	Tagged!U dat;
	dat.initialize!0(10);
	auto mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.object);
	assert(mujson["x"].type == JSONType.integer);
	assert(mujson["x"].integer == 10);
	
	dat.set!1 = "xxx";
	mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.object);
	assert(mujson["str"].type == JSONType.string);
	assert(mujson["str"].str == "xxx");
}
///
@system unittest
{
	struct A{ int a; int b; }
	struct B{ int a; int c; }
	union U1 { A a; B b; }
	Tagged!U1 dat1;
	dat1.initialize!0(100,200);
	auto mujson1 = _serializeToJsonImpl(dat1);
	assert(mujson1.type == JSONType.object);
	assert(mujson1["a"].type == JSONType.object);
	assert(mujson1["a"]["a"].integer == 100);
	assert(mujson1["a"]["b"].type == JSONType.integer);
	assert(mujson1["a"]["b"].integer == 200);
	
	struct E{ int a; int b;}
	struct F{ int a; int b;}
	union U3 { E a; F b; }
	Tagged!U3 dat3;
	dat3.initialize!1(100,200);
	auto mujson3 = _serializeToJsonImpl(dat3);
	assert(mujson3.type == JSONType.object);
	assert(mujson3["b"]["a"].type == JSONType.integer);
	assert(mujson3["b"]["a"].integer == 100);
	assert(mujson3["b"]["b"].type == JSONType.integer);
	assert(mujson3["b"]["b"].integer == 200);
}

// - Endataなら、{<タグ>: <データ>}のオブジェクトになる
private auto ref JSONValue _serializeToJsonImpl(E)(in Endata!E dat) @property
{
	import std.conv;
	switch (dat.tag)
	{
		static foreach (tag; memberTags!(Endata!E))
		{
		case tag:
			return JSONValue([tag.text(): dat.get!tag.serializeToJson()]);
		}
		default:
			return JSONValue((JSONValue[string]).init);
	}
}
///
@system unittest
{
	enum E { @data!int x, @data!string str }
	mixin EnumMemberAlieses!E;
	Endata!E dat;
	dat.initialize!x(10);
	auto mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.object);
	assert(mujson["x"].integer == 10);
	
	dat.set!str = "xxx";
	mujson = _serializeToJsonImpl(dat);
	assert(mujson.type == JSONType.object);
	assert(mujson["str"].str == "xxx");
}

//
private JSONValue _serializeToJsonImpl(Types...)(in Tuple!Types dat) @trusted
{
	import std.meta: allSatisfy;
	enum bool isAvailableFieldName(string fieldName) = fieldName.length > 0;
	static if (allSatisfy!(isAvailableFieldName, Tuple!Types.fieldNames))
	{
		// すべてに名前がついている場合
		auto ret = JSONValue.emptyObject;
		static foreach (idx, memberName; Tuple!Types.fieldNames)
			ret.setValue(memberName, serializeToJson(dat[idx]));
		return ret;
	}
	else
	{
		// 名前のないフィールドがある場合は名前を無視して配列にしてしまう
		auto ret = JSONValue.emptyArray;
		static foreach (idx; 0..Tuple!Types.length)
			ret.array ~= serializeToJson(dat[idx]);
		return ret;
	}
}

@safe unittest
{
	auto dat1 = Tuple!(int, "test", string, "data")(10, "test");
	auto js1 = _serializeToJsonImpl(dat1);
	assert(js1.type == JSONType.object);
	assert("test" in js1);
	assert(js1["test"].type == JSONType.integer);
	assert(js1["test"].integer == 10);
	assert("data" in js1);
	assert(js1["data"].type == JSONType.string);
	assert(js1["data"].str == "test");
	
	auto dat2 = Tuple!(int, string)(10, "test");
	auto js2 = _serializeToJsonImpl(dat2);
	assert(js2.type == JSONType.array);
	assert((() @trusted => js2.array.length)() == 2);
	assert(js2[0].type == JSONType.integer);
	assert(js2[0].integer == 10);
	assert(js2[1].type == JSONType.string);
	assert(js2[1].str == "test");
}

/*******************************************************************************
 * serialize data to JSON
 * 
 * クラス・インターフェースの参照とポインタが`null`の場合は、`json`プロパティを呼ばずに
 * `null`を出力する。ポインタは参照先の値を出力する(`void*`と関数ポインタは非対応)。
 * 循環した参照は検出しない。
 */
JSONValue serializeToJson(T)(in T data)
{
	static if (isDataPointer!T)
	{
		return data is null ? JSONValue(null) : serializeToJson(*data);
	}
	else static if (isJSONizableRaw!T)
	{
		return jsonOrNull(data);
	}
	else static if (is(typeof(_serializeToJsonImpl(data)): JSONValue))
	{
		return _serializeToJsonImpl(data);
	}
	else static if (isArray!T)
	{
		JSONValue[] jvAry;
		auto len = data.length;
		jvAry.length = len;
		foreach (idx; 0..len)
			jvAry[idx] = serializeToJson(data[idx]);
		return JSONValue(jvAry);
	}
	else static if (isAssociativeArray!T)
	{
		JSONValue[string] jvObj;
		foreach (pair; data.byPair)
			jvObj[pair.key.to!string()] = serializeToJson(pair.value);
		return JSONValue(jvObj);
	}
	else
	{
		if (isNullRef(data))
			return JSONValue(null);
		JSONValue ret;
		static foreach (memberIdx, member; T.tupleof)
		{{
			static if (!hasIgnore!member)
			{
				static if (hasIgnoreIf!member)
				{
					if (!getPredIgnoreIf!member(data))
					{
						static if (hasName!member)
						{
							enum fieldName = getName!member;
						}
						else
						{
							enum fieldName = __traits(identifier, member);
						}
						static if (hasConvBy!member)
						{
							ret[fieldName] = convTo!(member, JSONValue)(data.tupleof[memberIdx]);
						}
						else static if (isJSONizableRaw!(typeof(member)))
						{
							ret[fieldName] = jsonOrNull(data.tupleof[memberIdx]);
						}
						else
						{
							ret[fieldName] = serializeToJson(data.tupleof[memberIdx]);
						}
					}
				}
				else
				{
					static if (hasName!member)
					{
						enum fieldName = getName!member;
					}
					else
					{
						enum fieldName = __traits(identifier, member);
					}
					static if (hasConvBy!member)
					{
						ret[fieldName] = convTo!(member, JSONValue)(data.tupleof[memberIdx]);
					}
					else static if (isJSONizableRaw!(typeof(member)))
					{
						ret[fieldName] = jsonOrNull(data.tupleof[memberIdx]);
					}
					else
					{
						ret[fieldName] = serializeToJson(data.tupleof[memberIdx]);
					}
				}
			}
		}}
		return ret;
	}
}

/// ditto
string serializeToJsonString(T)(in T data, JSONOptions options = JSONOptions.none)
{
	return serializeToJson(data).toPrettyString(options);
}

/// ditto
void serializeToJsonFile(T)(in T data, string jsonfile, JSONOptions options = JSONOptions.none)
{
	import std.file, std.encoding;
	auto contents = serializeToJsonString(data, options);
	std.file.write(jsonfile, contents);
}

//
private void _deserializeFromJsonImpl(Types...)(ref SumType!Types dat, in JSONValue json)
{
	import std.sumtype: canMatch, match;
	alias MU = SumType!Types;
	final switch (json.type)
	{
	case JSONType.null_:
		() @trusted { dat = MU.init; }();
		break;
	case JSONType.string:
		static if (canMatch!(MU, string))
			() @trusted { dat = json.str; }();
		break;
	case JSONType.integer:
		static if (canMatch!(MU, long))
			() @trusted { dat = json.integer; }();
		else static if (canMatch!(MU, int))
			() @trusted { dat = json.integer; }();
		else static if (canMatch!(MU, short))
			() @trusted { dat = json.integer; }();
		else static if (canMatch!(MU, byte))
			() @trusted { dat = json.integer; }();
		break;
	case JSONType.uinteger:
		static if (canMatch!(MU, ulong))
			() @trusted { dat = json.uinteger; }();
		else static if (canMatch!(MU, uint))
			() @trusted { dat = json.uinteger; }();
		else static if (canMatch!(MU, ushort))
			() @trusted { dat = json.uinteger; }();
		else static if (canMatch!(MU, ubyte))
			() @trusted { dat = json.uinteger; }();
		break;
	case JSONType.float_:
		static if (canMatch!(MU, real))
			() @trusted { dat = json.floating; }();
		else static if (canMatch!(MU, double))
			() @trusted { dat = json.floating; }();
		else static if (canMatch!(MU, float))
			() @trusted { dat = json.floating; }();
		break;
	case JSONType.array:
		// 配列型の候補を選択
		alias AryTypes = Filter!(isArray, MU.Types);
		static if (AryTypes.length == 0)
		{
			// 配列型がないなら無視
			return;
		}
		else static if (AryTypes.length == 1)
		{
			// 配列型が1つならそれを最優先で選択
			() @trusted { dat = deserializeFromJson!(AryTypes[0])(tmp, json); }();
			return;
		}
		else
		{
			// 配列型が複数ある場合は1つ目のデータの要素で決定
			if (json.array.length == 0)
				() @trusted { dat = MU.init; }();
			import std.meta;
			alias ElementTypes = staticMap!(ForeachType, AryTypes);
			SumType!ElementTypes datElm;
			datElm.deserializeFromJson(json.array[0]);
			import std.sumtype: match;
			datElm.match!(
				(_){
					alias AryType = MU.Types[staticIndexOf!(typeof(_), ElementTypes)];
					() @trusted { dat = json.deserializeFromJson!AryType(); }();
				}
			);
			return;
		}
		assert(0);
	case JSONType.object:
		// オブジェクト型の候補を選択
		enum bool isObjType(T) = isAggregateType!T || isAssociativeArray!T;
		alias ObjTypes = Filter!(isObjType, Types);
		static if (ObjTypes.length == 0)
		{
			// オブジェクト型がないなら無視
		}
		else static if (ObjTypes.length == 1)
		{
			// オブジェクト型が1つならそれを最優先で選択
			() @trusted { dst = deserializeFromJson!(ObjTypes[0])(json); }();
		}
		else
		{
			// キーメンバーがすべて違う場合は、キーメンバーを持っている型を使用する
			static if (_isKeyAllUnique!ObjTypes)
			{
				static foreach (ObjType; ObjTypes)
				{{
					bool matchKeys = true;
					static foreach (memberName; getKeyMemberNames!ObjType)
						matchKeys &= cast(bool)(memberName in json);
					if (matchKeys)
					{
						() @trusted { dat = deserializeFromJson!ObjType(json); }();
						return;
					}
				}}
			}
			else
			{
				// オブジェクト型が複数ある場合はキーデータの要素で決定
				static foreach (idx; 0..ObjTypes.length)
				{
					// キーメンバーをすべて持っている型を探す
					static foreach (kind; _getKinds!(ObjTypes[idx], uniqueKey!(MU, "_tag"), staticIndexOf!(ObjTypes[idx], MU.Types)))
					{
						if (auto v = kind.key in json)
						{
							if (*v == kind.value)
							{
								() @trusted { dat = deserializeFromJson!(ObjTypes[idx])(json); }();
								return;
							}
						}
					}
				}
			}
		}
		break;
	case JSONType.true_:
	case JSONType.false_:
		static if (hasType!(TypeEnum!Types, bool))
			() @trusted { dat = src.boolean; }();
		break;
	}
}
//
@system unittest
{
	struct A{ @key @value!1 int a; int b; }
	struct B{ @key @value!2 int a; int c; }
	struct C{ int a; @key @value!1 int b; @key @value!1 int c; }
	struct D{ int a; int b; @key int c; }
	import std.sumtype: match;
	SumType!(A, B) dat1;
	auto mujson1 = JSONValue(["a": JSONValue(1), "b": JSONValue(10)]);
	_deserializeFromJsonImpl(dat1, mujson1);
	auto result = dat1.match!(
		(A a) => 1,
		(B b) => 2,
	);
	assert(result == 1);
	
	SumType!(A[], B[]) dat2;
	auto mujson2 = JSONValue([JSONValue(["a": 1]), JSONValue(["b": 10])]);
	_deserializeFromJsonImpl(dat2, mujson2);
	result = dat2.match!(
		(A[] a) => 1,
		(B[] b) => 2,
	);
	assert(result == 1);
	
	SumType!(A, D) dat3;
	auto mujson3 = JSONValue(["c": 10]);
	_deserializeFromJsonImpl(dat3, mujson3);
	result = dat3.match!(
		(A a) => 1,
		(D b) => 2,
	);
	assert(result == 2);
}
@system unittest
{
	import std.sumtype: match;
	@kind("$type", "a") struct A{ int a; int b; }
	@kind("$type", "b") struct B{ int a; int c; }
	SumType!(A, B) dat1;
	auto mujson1 = JSONValue(["$type": JSONValue("b"), "a": JSONValue(1), "c": JSONValue(10)]);
	_deserializeFromJsonImpl(dat1, mujson1);
	auto result = dat1.match!(
		(A a) => 42,
		(B b) => b.c,
	);
	assert(result == 10);
}



// - TypeEnumなら、まず型で 数値/文字列/配列/オブジェクト でそれぞれかぶりがないか検証する
//   - 数値→一番大きい数値型として復元する。
//   - 配列→デシリアライズの際には配列要素の最初の型として復元する。
//     要素がない場合は最初の配列型として復元する。
//   - オブジェクト→タグ
//     1. 型に@kind(name, value)をつけるまたは@kind(value)をつける
//        この場合JSONにnameで指定した名称のキーができる。省略した場合は"kind"のキーができる。
//        デシリアライズの際にはnameの値がvalueで指定した値かどうかを型の順に走査し、最初にヒットしたものに復元する。
//     2. すべてのオブジェクトで、メンバに@keyおよび@valueを付ける
//        すべての@keyで指定されたメンバの値が@valueと一致するかで判別する
//     3. すべてのオブジェクトで、メンバにsize, type, kind, tagのいずれかがある
//        - type: 型名が値となって判別する
//        - kind: 型名が値となって判別する
//        - tag:  番号が値となって判別する
//     4. キー指定がないなら"_tag"というキー名に番号でタグをつける
private void _deserializeFromJsonImpl(Types...)(ref TypeEnum!Types dat, in JSONValue json)
{
	alias MU = TypeEnum!Types;
	final switch (json.type)
	{
	case JSONType.null_:
		dat.clear();
		break;
	case JSONType.string:
		static if (hasType!(MU, string))
			dat.initialize(json.str);
		break;
	case JSONType.integer:
		static if (hasType!(MU, long))
			dat.initialize!long(json.integer);
		else static if (hasType!(MU, int))
			dat.initialize!int(json.integer);
		else static if (hasType!(MU, short))
			dat.initialize!short(json.integer);
		else static if (hasType!(MU, byte))
			dat.initialize!byte(json.integer);
		break;
	case JSONType.uinteger:
		static if (hasType!(MU, ulong))
			dat.initialize!ulong(json.uinteger);
		else static if (hasType!(MU, uint))
			dat.initialize!uint(json.uinteger);
		else static if (hasType!(MU, ushort))
			dat.initialize!ushort(json.uinteger);
		else static if (hasType!(MU, ubyte))
			dat.initialize!ubyte(json.uinteger);
		break;
	case JSONType.float_:
		static if (hasType!(MU, real))
			dat.initialize!real(json.floating);
		else static if (hasType!(MU, double))
			dat.initialize!double(json.floating);
		else static if (hasType!(MU, float))
			dat.initialize!float(json.floating);
		break;
	case JSONType.array:
		// 配列型の候補を選択
		alias AryTypes = Filter!(isArray, Types);
		static if (AryTypes.length == 0)
		{
			// 配列型がないなら無視
			return;
		}
		else static if (AryTypes.length == 1)
		{
			// 配列型が1つならそれを最優先で選択
			AryTypes[0] tmp;
			deserializeFromJson(tmp, json);
			dst.initialize!(AryTypes[0])(tmp);
			return;
		}
		else
		{
			// 配列型が複数ある場合は1つ目のデータの要素で決定
			if (json.array.length == 0)
				dst.clear();
			import std.meta;
			TypeEnum!(staticMap!(ForeachType, AryTypes)) datElm;
			datElm.deserializeFromJson(srcDat.array[0]);
			final switch (datElm.tag)
			{
				static foreach (tag; memberTags!MU)
				{
				case tag:
					AryTypes[tag] ary;
					ary.deserializeFromJson(dat);
					dat.initialize!(AryTypes[tag])(ary);
					return;
				}
			}
		}
		assert(0);
	case JSONType.object:
		// オブジェクト型の候補を選択
		enum bool isObjType(T) = isAggregateType!T || isAssociativeArray!T;
		alias ObjTypes = Filter!(isObjType, Types);
		static if (ObjTypes.length == 0)
		{
			// オブジェクト型がないなら無視
		}
		else static if (ObjTypes.length == 1)
		{
			// オブジェクト型が1つならそれを最優先で選択
			ObjTypes[0] tmp;
			deserializeFromJson(tmp, json);
			dst.initialize!(ObjTypes[0])(tmp);
		}
		else
		{
			// オブジェクト型が複数ある場合はキーデータの要素で決定
			static foreach (tag; memberTags!MU)
			{
				static foreach (kind; _getKinds!(TypeFromTag!(MU, tag), uniqueKey!(MU, "_tag"), tag))
				{
					if (auto v = kind.key in json)
					{
						if (*v == kind.value)
						{
							dat.initialize!tag(deserializeFromJson!(TypeFromTag!(MU, tag))(json));
							return;
						}
					}
				}
			}
		}
		break;
	case JSONType.true_:
	case JSONType.false_:
		static if (hasType!(TypeEnum!Types, bool))
			dat.initialize!bool(src.boolean);
		break;
	}
}

//
@system unittest
{
	struct A{ @key @value!1 int a; int b; }
	struct B{ @key @value!2 int a; int c; }
	struct C{ int a; @key @value!1 int b; @key @value!1 int c; }
	struct D{ int a; @key @value!1 int b; @key @value!2 int c; }
	
	TypeEnum!(A, B) dat1;
	auto mujson1 = JSONValue(["a": JSONValue(1), "b": JSONValue(10)]);
	_deserializeFromJsonImpl(dat1, mujson1);
	assert(dat1.tag == 0);
	assert(dat1.get!A.a == 1);
	assert(dat1.get!A.b == 10);
}

// Tagged
private void _deserializeFromJsonImpl(U)(ref Tagged!U dst, in JSONValue src)
{
	foreach (k, v; src.object)
	{
		switch (k)
		{
			static foreach (tag, memberName; FieldNameTuple!U)
			{
			case memberName:
				typeof(__traits(getMember, U, memberName)) dat;
				dat.deserializeFromJson(v);
				dst.initialize!tag(dat);
				return;
			}
			default:
				break;
		}
	}
}
///
@system unittest
{
	union U { int x; string str; }
	Tagged!U dat;
	auto jv = JSONValue(["x": JSONValue(10)]);
	_deserializeFromJsonImpl(dat, jv);
	assert(dat.x == 10);
}

/// Endata
private void _deserializeFromJsonImpl(E)(ref Endata!E dst, in JSONValue src)
{
	foreach (k, v; src.object)
	{
		auto e = to!E(k);
		switch (e)
		{
			static foreach (tag; memberTags!(Endata!E))
			{
			case tag:
				TypeFromTag!(Endata!E, tag) dat;
				dat.deserializeFromJson(v);
				dst.initialize!tag(dat);
				return;
			}
			default:
				break;
		}
	}
}

@system unittest
{
	enum E { @data!int x, @data!string str }
	mixin EnumMemberAlieses!E;
	Endata!E dat;
	auto jv = JSONValue(["x": JSONValue(10)]);
	_deserializeFromJsonImpl(dat, jv);
	assert(dat.x == 10);
}

private void _deserializeFromJsonImpl(Types...)(ref Tuple!Types dst, in JSONValue src) @trusted
{
	import std.meta: allSatisfy;
	enum bool isAvailableFieldName(string fieldName) = fieldName.length > 0;
	static if (allSatisfy!(isAvailableFieldName, Tuple!Types.fieldNames))
	{
		// すべてに名前がついている場合
		static foreach (idx, memberName; Tuple!Types.fieldNames)
			dst[idx].deserializeFromJson(src.getValue!JSONValue(memberName));
	}
	else
	{
		// 名前のないフィールドがある場合は名前を無視して配列にしてしまう
		if (src.type == JSONType.array && src.array.length == Tuple!Types.Types.length)
			static foreach (idx, Type; Tuple!Types.Types)
				dst[idx].deserializeFromJson(src[idx]);
	}
}

@safe unittest
{
	Tuple!(int, "test", string, "data") dat1;
	auto js1 = JSONValue(["test": JSONValue(10), "data": JSONValue("test")]);
	dat1._deserializeFromJsonImpl(js1);
	assert(dat1.test == 10);
	assert(dat1.data == "test");
	
	Tuple!(int, string) dat2;
	auto js2 = JSONValue([JSONValue(10), JSONValue("test")]);
	dat2._deserializeFromJsonImpl(js2);
	assert(dat2[0] == 10);
	assert(dat2[1] == "test");
}

/*******************************************************************************
 * deserialize data from JSON
 * 
 * クラスのインスタンスとポインタの参照先は生成しない。変換先が`null`の場合は、`null`のままとする。
 * 先に生成しておくか、`@convBy`などの変換関数で生成すること。
 * ただし、`json`プロパティのgetterとsetterを持つクラスは、引数のないコンストラクタで生成する。
 * 入力が`null`の場合は、既にあるインスタンスを変更しない。
 */
void deserializeFromJson(T)(ref T data, in JSONValue json)
{
	static if (isDataPointer!T)
	{
		// 参照先を書き換えられないポインタは、読み込みの対象外とする
		static if (isMutable!(PointerTarget!T))
		{
			// nullは値がないことを表すため、参照先を変更しない
			if (data !is null && !json.isNull)
				deserializeFromJson(*data, json);
		}
	}
	else static if (isJSONizableRaw!T)
	{
		cast(void)fromJson(json, data);
	}
	else static if (__traits(compiles, _deserializeFromJsonImpl(data, json)))
	{
		_deserializeFromJsonImpl(data, json);
	}
	else static if (isArray!T)
	{
		if (json.type != JSONType.array)
			return;
		auto jvAry = (() @trusted => json.array)();
		static if (isDynamicArray!T)
			data.length = jvAry.length;
		foreach (idx, ref dataElm; data)
			deserializeFromJson(dataElm, jvAry[idx]);
	}
	else static if (isAssociativeArray!T)
	{
		if (json.type != JSONType.object)
			return;
		data.clear();
		alias KeyType = typeof(data.byKey.front);
		alias ValueType = typeof(data.byValue.front);
		foreach (pair; (() @trusted => json.object)().byPair)
		{
			import std.algorithm: move;
			data.update(pair.key.to!KeyType(),
			{
				ValueType ret;
				deserializeFromJson(ret, pair.value);
				return ret.move();
			}, (ref ValueType ret)
			{
				deserializeFromJson(ret, pair.value);
				return ret;
			});
		}
	}
	else
	{
		static if (is(T == class) || is(T == interface))
		{
			// インスタンスは生成しない。また、入力がnullの場合は既にあるインスタンスを変更しない
			if (data is null || json.isNull)
				return;
		}
		static foreach (memberIdx, member; T.tupleof)
		{{
			static if (!hasIgnore!member)
			{
				static if (hasName!member)
				{
					enum fieldName = getName!member;
				}
				else
				{
					enum fieldName = __traits(identifier, member);
				}
				static if (hasConvBy!member)
				{
					static if (hasEssential!member)
					{
						data.tupleof[memberIdx] = convFrom!(member, JSONValue)(json[fieldName]);
					}
					else
					{
						if (auto pJsonValue = fieldName in json)
						{
							try
								data.tupleof[memberIdx] = convFrom!(member, JSONValue)(*pJsonValue);
							catch (Exception e)
							{
								/* ignore */
							}
						}
						
					}
				}
				else static if (isJSONizableRaw!(typeof(member)))
				{
					static if (hasEssential!member)
					{
						cast(void)fromJson(json[fieldName], data.tupleof[memberIdx]);
					}
					else
					{
						import std.algorithm: move;
						auto tmp = json.getValue(fieldName, data.tupleof[memberIdx]);
						move(tmp, data.tupleof[memberIdx]);
					}
				}
				else
				{
					static if (hasEssential!member)
					{
						deserializeFromJson(data.tupleof[memberIdx], json[fieldName]);
					}
					else
					{
						if (auto pJsonValue = fieldName in json)
							deserializeFromJson(data.tupleof[memberIdx], *pJsonValue);
					}
				}
			}
		}}
	}
}

/// ditto
T deserializeFromJson(T)(in JSONValue jv)
{
	T ret;
	ret.deserializeFromJson(jv);
	return ret;
}

/// ditto
void deserializeFromJsonString(T)(ref T data, string jsonContents)
{
	deserializeFromJson(data, parseJSON(jsonContents));
}

/// ditto
T deserializeFromJsonString(T)(string jsonContents)
{
	T ret;
	ret.deserializeFromJsonString(jsonContents);
	return ret;
}

/// ditto
void deserializeFromJsonFile(T)(ref T data, string jsonFile)
{
	import std.file;
	deserializeFromJsonString(data, std.file.readText(jsonFile));
}

/// ditto
T deserializeFromJsonFile(T)(string jsonFile)
{
	T ret;
	ret.deserializeFromJsonFile(jsonFile);
	return ret;
}

///
@system unittest
{
	import std.exception, std.datetime.systime;
	struct UnionDataA{ @key @value!1 int a; @name("hogeB") int b; }
	struct UnionDataB{ @key @value!2 int a; int c; }
	alias TE = TypeEnum!(UnionDataA, UnionDataB);
	enum EnumDataA { @data!int x, @data!string str }
	alias ED = Endata!EnumDataA;
	
	static struct Point
	{
		@name("xValue")
		int x;
		@name("yValue")
		int y = 10;
	}
	static struct Data
	{
		string key;
		int    value;
		@ignore    int    testval;
		@essential Point  pt;
		Point[] points;
		Point[string] pointMap;
		TE te;
		ED ed;
		
		@converter!SysTime(jv=>SysTime.fromISOExtString(jv.str),
		                   v =>JSONValue(v.toISOExtString()))
		SysTime time;
	}
	Data x, y, z;
	x.key = "xxx";
	x.value = 200;
	x.pt.x = 300;
	x.pt.y = 400;
	x.testval = 100;
	x.te = UnionDataA(1, 2);
	x.ed.initialize!(EnumDataA.str)("test");
	auto tim = Clock.currTime();
	x.time = tim;
	y.testval = 200;
	JSONValue jv1     = serializeToJson(x);
	string    jsonStr = jv1.toPrettyString();
	JSONValue jv2     = parseJSON(jsonStr);
	y = deserializeFromJson!Data(jv2);
	assert(x != y);
	y.testval = x.testval;
	assert(x == y);
	assert(jv1["pt"]["xValue"].integer == 300);
	assert(jv1["pt"]["yValue"].integer == 400);
	assert(jv1["time"].str == tim.toISOExtString());
	assert(jv1["te"]["hogeB"].integer == 2);
	assert(jv1["ed"]["str"].str == "test");
	
	auto e1 = z.deserializeFromJson(parseJSON(`{}`)).collectException;
	import std.stdio;
	assert(e1);
	assert(e1.msg == "Key not found: pt");
	
	auto e2json = parseJSON(`{"pt": {}}`);
	auto e2 = z.deserializeFromJson(e2json).collectException;
	assert(!e2);
	assert(z.pt.y == 10);
	assert(z.time == SysTime.init);
	
	scope (exit)
	{
		import std.file;
		if ("test.json".exists)
			"test.json".remove();
	}
	
	x.serializeToJsonFile("test.json", JSONOptions.doNotEscapeSlashes);
	z = deserializeFromJsonFile!Data("test.json");
	assert(x != z);
	z.testval = x.testval;
	assert(x == z);
	
	Data[] datAry1, datAry2;
	Data[string] datMap1, datMap2;
	auto teInitDat = TE(UnionDataA(1,7));
	ED edInitDat;
	edInitDat.initialize!(EnumDataA.str)("test");
	datAry1 = [Data("x", 10, 0, Point(1,2), [Point(3,4)], ["PT": Point(5,6)], teInitDat, edInitDat, tim)];
	datMap1 = ["Data": Data("x", 10, 0, Point(1,2), [Point(3,4)], ["PT": Point(5,6)], teInitDat, edInitDat, tim)];
	datAry1.serializeToJsonFile("test.json");
	datAry2.deserializeFromJsonFile("test.json");
	datMap1.serializeToJsonFile("test.json");
	datMap2.deserializeFromJsonFile("test.json");
	assert(datAry1[0].points[0] == Point(3,4));
	assert(datAry1[0].pointMap["PT"] == Point(5,6));
	assert(datMap1["Data"].points[0] == Point(3,4));
	assert(datMap1["Data"].pointMap["PT"] == Point(5,6));
	assert(datAry2[0].points[0] == Point(3,4));
	assert(datAry2[0].pointMap["PT"] == Point(5,6));
	assert(datMap2["Data"].points[0] == Point(3,4));
	assert(datMap2["Data"].pointMap["PT"] == Point(5,6));
}


@system unittest
{
	enum EnumVal
	{
		val1,
		val2
	}
	struct Data
	{
		EnumVal val;
	}
	Data data1 = Data(EnumVal.val1), data2 = Data(EnumVal.val2);
	auto jv = data1.serializeToJson();
	data2.deserializeFromJson(jv);
	assert(data1.val == data2.val);
}


@system unittest
{
	struct Data
	{
		string[uint] map;
	}
	Data data1 = Data([1: "1"]);
	Data data2 = Data([2: "2"]);
	auto jv = data1.serializeToJson();
	data2.deserializeFromJson(jv);
	assert(1 in data1.map);
	assert(1 in data2.map);
	assert(2 !in data2.map);
	assert(data2.map[1] == "1");
}

@system unittest
{
	static struct Data
	{
		string data1;
		@ignoreIf!(dat => dat.data2.length == 0)
		string data2;
	}
	Data data1 = Data("aaa", null);
	auto jv = data1.serializeToJson();
	assert("data2" !in jv);
}



///
JSONValue deepCopy(in JSONValue v) @property
{
	final switch (v.type)
	{
	case JSONType.null_:
	case JSONType.string:
	case JSONType.integer:
	case JSONType.uinteger:
	case JSONType.float_:
	case JSONType.true_:
	case JSONType.false_:
		return v;
	case JSONType.object:
		JSONValue[string] ret;
		foreach (key, val; v.object)
			ret[key] = deepCopy(val);
		return JSONValue(ret);
	case JSONType.array:
		auto ret = appender!(JSONValue[]);
		foreach (e; v.array)
			ret ~= deepCopy(e);
		return JSONValue(ret.data);
	}
}

@system unittest
{
	auto jv1 = JSONValue(["a": "A"]);
	auto jv2 = jv1;
	auto jv3 = jv1.deepCopy();
	jv1["a"] = "XXX";
	assert(jv1["a"].str == "XXX");
	assert(jv2["a"].str == "XXX");
	assert(jv3["a"].str == "A");
}
@system unittest
{
	auto jv1 = JSONValue(["a": ["A", "B", "C"]]);
	auto jv2 = jv1;
	auto jv3 = jv1.deepCopy();
	jv1["a"][0] = "XXX";
	assert(jv1["a"][0].str == "XXX");
	assert(jv2["a"][0].str == "XXX");
	assert(jv3["a"][0].str == "A");
}

/*******************************************************************************
 * JWT
 */
struct JWTValue
{
private:
	import std.digest.hmac;
	import std.digest.sha;
	import std.exception: enforce;
	import std.string: representation;
	import voile.crypto:
		ECDSAP256Signer, ECDSAP256Verifier, createECDSAP256PublicKey,
		ECDSAP256KSigner, ECDSAP256KVerifier, createECDSAP256KPublicKey;
	alias ES256Signer   = ECDSAP256Signer!SHA256;
	alias ES256Verifier = ECDSAP256Verifier!SHA256;
	alias ES256KSigner   = ECDSAP256KSigner!SHA256;
	alias ES256KVerifier = ECDSAP256KVerifier!SHA256;
	immutable(ubyte)[] _key;
	JSONValue          _payload;
	JSONValue[string]  _headers;
	immutable(ubyte)[] _signature;
	
	// 鍵の長さとalgの組み合わせは外部から与えられたトークンで決まるため、Errorではなく例外にする
	static ubyte[32] _toECDSAKey(const(ubyte)[] key) @safe pure
	{
		enforce(key.length >= 32, "JWT key for ES256/ES256K must be at least 32 bytes");
		ubyte[32] ret = key[0..32];
		return ret;
	}
public:
	/***************************************************************************
	 * 
	 */
	string type;
	
	/***************************************************************************
	 * 
	 */
	enum Algorithm
	{
		HS256, HS384, HS512, ES256, ES256K
	}
	/// ditto
	Algorithm algorithm = Algorithm.HS256;
	
	
	/***************************************************************************
	 * コンストラクター
	 * 
	 * トークンを渡した場合は、`key` で署名を検証してから読み込む。`key` が `null` の場合は、`key` による検証を行わない。
	 * 
	 * `ES256` と `ES256K` では、`key` の先頭の32バイトを秘密鍵として使用する。
	 * 
	 * Throws:
	 *      トークンの形式が不正な場合や、検証に失敗した場合は `Exception` を投げる。
	 *      トークンの `alg` が `ES256` か `ES256K` で、`key` が32バイトに満たない場合も同様。
	 */
	this(const(char)[] jwt, const(ubyte)[] key = null)
	{
		import std.base64;
		alias B64 = Base64URLNoPadding;
		auto jwtElms = split(jwt, '.');
		enforce(jwtElms.length == 3, "Unknown format");
		auto hdr = parseJSON(cast(const(char)[])decodeBase64URL(jwtElms[0]));
		foreach (k, v; hdr.object)
			_headers[k] = v;
		type = enforce("typ" in _headers, "Unknown format").str;
		switch (enforce("alg" in _headers, "Unknown format").str)
		{
		case "HS256":
			algorithm = Algorithm.HS256;
			break;
		case "HS384":
			algorithm = Algorithm.HS384;
			break;
		case "HS512":
			algorithm = Algorithm.HS512;
			break;
		case "ES256":
			algorithm = Algorithm.ES256;
			break;
		case "ES256K":
			algorithm = Algorithm.ES256K;
			break;
		default:
			enforce(false, "Unsupported algorithm");
		}
		_headers.remove("typ");
		_headers.remove("alg");
		
		auto signedMessage = jwt[0..jwtElms[0].length + 1 + jwtElms[1].length].representation;
		
		static immutable verrmsg = "JWT verification is failed";
		final switch (algorithm)
		{
		case Algorithm.HS256:
			if (key !is null)
				enforce(B64.encode(signedMessage.hmac!SHA256(key)) == jwtElms[2], verrmsg);
			break;
		case Algorithm.HS384:
			if (key !is null)
				enforce(B64.encode(signedMessage.hmac!SHA384(key)) == jwtElms[2], verrmsg);
			break;
		case Algorithm.HS512:
			if (key !is null)
				enforce(B64.encode(signedMessage.hmac!SHA512(key)) == jwtElms[2], verrmsg);
			break;
		case Algorithm.ES256:
			if (auto jwk = "jwk" in header)
			{
				enforce(jwk.object["kty"].str == "EC");
				enforce(jwk.object["crv"].str == "P-256");
				auto crvX = decodeBase64URL(jwk.object["x"].str);
				auto crvY = decodeBase64URL(jwk.object["y"].str);
				enforce(crvX.length == 32);
				enforce(crvY.length == 32);
				ubyte[65] pubKey = staticArray!65(cast(ubyte[])[0x04] ~ crvX[0..32] ~ crvY[0..32]);
				auto sign = decodeBase64URL(jwtElms[2]);
				enforce(ES256Verifier(pubKey).verify(sign, signedMessage), verrmsg);
			}
			if (key !is null)
			{
				auto pubKey = createECDSAP256PublicKey(_toECDSAKey(key));
				auto sign = decodeBase64URL(jwtElms[2]);
				enforce(ES256Verifier(pubKey).verify(sign, signedMessage), verrmsg);
			}
			break;
		case Algorithm.ES256K:
			if (auto jwk = "jwk" in header)
			{
				enforce(jwk.object["kty"].str == "EC");
				enforce(jwk.object["crv"].str == "P-256K");
				auto crvX = decodeBase64URL(jwk.object["x"].str);
				auto crvY = decodeBase64URL(jwk.object["y"].str);
				enforce(crvX.length == 32);
				enforce(crvY.length == 32);
				ubyte[65] pubKey = staticArray!65(cast(ubyte[])[0x04] ~ crvX[0..32] ~ crvY[0..32]);
				auto sign = decodeBase64URL(jwtElms[2]);
				enforce(ES256KVerifier(pubKey).verify(sign, signedMessage), verrmsg);
			}
			if (key !is null)
			{
				auto pubKey = createECDSAP256KPublicKey(_toECDSAKey(key));
				auto sign = decodeBase64URL(jwtElms[2]);
				enforce(ES256KVerifier(pubKey).verify(sign, signedMessage), verrmsg);
			}
			break;
		}
		
		_key = key.idup;
		_payload = parseJSON(cast(const(char)[])decodeBase64URL(jwtElms[1]));
		_signature = decodeBase64URL(jwtElms[2]);
	}
	
	/// ditto
	this(const(char)[] jwt, const(char)[] key)
	{
		this(jwt, key.representation);
	}
	
	/// ditto
	this(const(char)[] typ, Algorithm algo, const(ubyte)[] key, JSONValue payload) @safe
	{
		type = typ.idup;
		algorithm = algo;
		_key = key.idup;
		_payload = payload;
	}
	
	/// ditto
	this(const(char)[] typ, Algorithm algo, const(char)[] key, JSONValue payload) @safe
	{
		this(typ, algo, key.representation, payload);
	}
	
	/// ditto
	this(const(char)[] typ, Algorithm algo, const(ubyte)[] key, JSONValue[string] payload) @safe
	{
		this(typ, algo, key, JSONValue(payload));
	}
	
	/// ditto
	this(const(char)[] typ, Algorithm algo, const(char)[] key, JSONValue[string] payload) @safe
	{
		this(typ, algo, key.representation, payload);
	}
	
	/// ditto
	this(const(char)[] typ, Algorithm algo, const(ubyte)[] key) @safe
	{
		this(typ, algo, key, JSONValue.init);
	}
	
	/// ditto
	this(const(char)[] typ, Algorithm algo, const(char)[] key) @safe
	{
		this(typ, algo, key.representation);
	}
	
	/// ditto
	this(Algorithm algo, const(ubyte)[] key, JSONValue payload) @safe
	{
		this("JWT", algo, key, payload);
	}
	
	/// ditto
	this(Algorithm algo, const(char)[] key, JSONValue payload) @safe
	{
		this(algo, key.representation, payload);
	}
	
	/// ditto
	this(Algorithm algo, const(ubyte)[] key, JSONValue[string] payload) @safe
	{
		this(algo, key, JSONValue(payload));
	}
	
	/// ditto
	this(Algorithm algo, const(char)[] key, JSONValue[string] payload) @safe
	{
		this(algo, key.representation, payload);
	}
	
	/// ditto
	this(Algorithm algo, const(ubyte)[] key) @safe
	{
		this("JWT", algo, key);
	}
	
	/// ditto
	this(Algorithm algo, const(char)[] key) @safe
	{
		this(algo, key.representation);
	}
	
	/***************************************************************************
	 * 
	 */
	void addHeader(string name, JSONValue value)
	{
		_headers[name] = value;
	}
	/// dittp
	void addHeader(string name, string value)
	{
		_headers[name] = JSONValue(value);
	}
	
	/***************************************************************************
	 * 
	 */
	void removeHeader(string name)
	{
		_headers.remove(name);
	}
	
	/***************************************************************************
	 * 
	 */
	JSONValue header() const
	{
		auto ret = JSONValue(["alg": algorithm.to!string, "typ": type]);
		foreach (name, value; _headers)
			ret.object[name] = value;
		return ret;
	}
	
	/***************************************************************************
	 * 
	 */
	immutable(ubyte)[] signature() const
	{
		return _signature;
	}
	
	/***************************************************************************
	 * 
	 */
	void key(string key)
	{
		_key = key.representation;
	}
	/// dittp
	void key(const(ubyte)[] key)
	{
		_key = key.idup;
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JSONValue) opIndex(string name) return inout
	{
		return _payload[name];
	}
	
	/***************************************************************************
	 * 
	 */
	void opIndexAssign(T)(auto ref T value, string name) return
	{
		_payload[name] = value;
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JSONValue) payload() return inout
	{
		return _payload;
	}
	
	/***************************************************************************
	 * 署名したトークンの文字列を取得する
	 * 
	 * Returns:
	 *      署名したトークン
	 * Throws:
	 *      `algorithm` が `ES256` か `ES256K` で、鍵が32バイトに満たない場合は `Exception` を投げる。
	 */
	string toString() const
	{
		string ret;
		import std.conv: text;
		import std.base64;
		alias B64 = Base64URLNoPadding;
		
		ret ~= B64.encode(header.toString().representation);
		ret ~= ".";
		ret ~= B64.encode(_payload.toString().representation);
		
		final switch (algorithm)
		{
		case Algorithm.HS256:
			return ret ~ "." ~ cast(string)B64.encode(ret.representation.hmac!SHA256(_key));
		case Algorithm.HS384:
			return ret ~ "." ~ cast(string)B64.encode(ret.representation.hmac!SHA384(_key));
		case Algorithm.HS512:
			return ret ~ "." ~ cast(string)B64.encode(ret.representation.hmac!SHA512(_key));
		case Algorithm.ES256:
			ubyte[32] key = _toECDSAKey(_key);
			return ret ~ "." ~ cast(string)B64.encode(ES256Signer(key).sign(ret.representation));
		case Algorithm.ES256K:
			ubyte[32] key = _toECDSAKey(_key);
			return ret ~ "." ~ cast(string)B64.encode(ES256KSigner(key).sign(ret.representation));
		}
	}
}

/// ditto
@system unittest
{
	import std.exception;
	static immutable testjwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
		~".eyJ0ZXN0a2V5IjoidGVzdHZhbHVlIn0"
		~".AXHSKa2ubvg6jMckkYaWgCXluhOamfFDk8y163X4DPs";
	
	auto jwt = JWTValue(JWTValue.Algorithm.HS256, "testsecret");
	jwt["testkey"] = "testvalue";
	assert(jwt.toString() == testjwt);
	
	auto jwt2 = JWTValue(testjwt, "testsecret");
	assert(jwt2["testkey"].str == "testvalue");
	assert(jwt2.toString() == jwt.toString());
	
	assertThrown(JWTValue(testjwt, "testsecret2"));
}

/// ditto
@system unittest
{
	import voile.crypto;
	import std.base64;
	import std.exception;
	auto prvKey = createECDSAP256PrivateKey();
	auto pubKey = createECDSAP256PublicKey(prvKey);
	auto jwt = JWTValue(JWTValue.Algorithm.ES256, prvKey[]);
	jwt["testkey"] = "testvalue";
	jwt.addHeader("jwk", JSONValue([
		"kty": "EC",
		"crv": "P-256",
		"x": Base64URLNoPadding.encode(pubKey[1..33]),
		"y": Base64URLNoPadding.encode(pubKey[33..$])]));
	auto jwt2 = JWTValue(jwt.toString(), prvKey[]);
	assert(jwt2.header["alg"].str == "ES256");
	assert(jwt2.header["jwk"]["kty"].str == "EC");
}
/// ditto
@system unittest
{
	import voile.crypto;
	import std.base64;
	import std.exception, std.string, std.digest.sha;
	static immutable ubyte[32] prvKey = x"EE86F0FFE640C1B58FDB6CBB627D885B05506C47579F45ACB137EF3830291627";
	static immutable ubyte[65] pubKey = (cast(immutable ubyte[])(x"04F254B59D63B76308B41EC30143E69A1A01924B8937643BC6"
		~ x"3ECE98FAEBAFFE72EE794E1D2B2A767041F2B4A5FE9794066FACA0B80F39DEDA3698410A4B1BFB2E"))[0..65].staticArray!65;
	static immutable testjwt1 = "eyJhbGciOiJFUzI1NiIsImp3ayI6eyJjcnYiOiJQLTI1NiIsImt0eSI6I"
		~ "kVDIiwieCI6IjhsUzFuV08zWXdpMEhzTUJRLWFhR2dHU1M0azNaRHZHUHM2WS11dXZfbkkiLCJ5Ijoi"
		~ "N25sT0hTc3FkbkJCOHJTbF9wZVVCbS1zb0xnUE9kN2FOcGhCQ2tzYi15NCJ9LCJ0eXAiOiJKV1QifQ"
		~ ".eyJ0ZXN0a2V5IjoidGVzdHZhbHVlIn0"
		~ ".ajzqzuj19A8nTAsg-1ar5c1hHj4b1iwi4QIz9ZJjKugkbnQ5JL9TM9zUFwD18iwPnkrAMDiybq41Hd4VTtkUiQ";
	auto jwt = JWTValue(testjwt1, (ubyte[]).init);
	auto msg = testjwt1[0..testjwt1.lastIndexOf('.')];
	assert(ECDSAP256Verifier!SHA256(pubKey).verify(jwt.signature, msg.representation));
	assert(jwt["testkey"].str == "testvalue");
}

@system unittest
{
	import voile.crypto;
	import std.base64;
	import std.exception;
	auto prvKey = createECDSAP256KPrivateKey();
	auto pubKey = createECDSAP256KPublicKey(prvKey);
	auto jwt = JWTValue(JWTValue.Algorithm.ES256K, prvKey[]);
	jwt["testkey"] = "testvalue";
	jwt.addHeader("jwk", JSONValue([
		"kty": "EC",
		"crv": "P-256K",
		"x": Base64URLNoPadding.encode(pubKey[1..33]),
		"y": Base64URLNoPadding.encode(pubKey[33..$])]));
	auto jwt2 = JWTValue(jwt.toString(), prvKey[]);
	assert(jwt2.header["alg"].str == "ES256K");
	assert(jwt2.header["jwk"]["kty"].str == "EC");
	assert(jwt2.header["jwk"]["crv"].str == "P-256K");
}

// ES256とES256Kでは、鍵が32バイトに満たなければ、検証でも署名でもExceptionになる
@system unittest
{
	import std.exception: assertThrown;
	static immutable ubyte[33] key = 1;
	foreach (algo; [JWTValue.Algorithm.ES256, JWTValue.Algorithm.ES256K])
	{
		auto jwt = JWTValue(algo, key[0 .. 32]);
		jwt["testkey"] = "testvalue";
		immutable token = jwt.toString();
		
		foreach (len; [0, 6, 31])
		{
			assertThrown!Exception(JWTValue(token, key[0 .. len]));
			assertThrown!Exception(JWTValue(algo, key[0 .. len]).toString());
		}
		// 鍵なしで読み込んだトークンは、署名できない
		auto jwtNoKey = JWTValue(token, (ubyte[]).init);
		assert(jwtNoKey["testkey"].str == "testvalue");
		assertThrown!Exception(jwtNoKey.toString());
		
		// 32バイトを超える鍵は、先頭の32バイトを使う
		foreach (len; [32, 33])
		{
			assert(JWTValue(token, key[0 .. len])["testkey"].str == "testvalue");
			auto signed = JWTValue(algo, key[0 .. len]);
			signed["testkey"] = "testvalue";
			assert(JWTValue(signed.toString(), key[0 .. 32])["testkey"].str == "testvalue");
		}
	}
}

// Base64URLとして不正なトークンは、どの部分が不正でもExceptionになる
@system unittest
{
	import std.base64: Base64URLNoPadding, Base64Exception;
	import std.exception: assertThrown;
	import std.format: format;
	import std.string: representation;
	static string enc(string src)
	{
		return Base64URLNoPadding.encode(src.representation).idup;
	}
	enum key = "01234567890123456789012345678901";
	enum hs = `{"typ":"JWT","alg":"HS256"}`;
	enum es = `{"typ":"JWT","alg":"%s"%s}`;
	enum jwk = `,"jwk":{"kty":"EC","crv":"%s","x":"%s","y":"%s"}`;
	immutable payload = enc(`{"a":1}`);
	
	void check(string token)
	{
		// 後ろに有効な文字が続く場合に、範囲外を読まないことも確かめる
		immutable buf = token ~ "AAAA";
		assertThrown!Base64Exception(JWTValue(buf[0 .. token.length], key), token);
		assertThrown!Base64Exception(JWTValue(buf[0 .. token.length], (ubyte[]).init), token);
	}
	
	foreach (bad; ["A", "AAAAA", "AA\0A"])
	{
		// ヘッダー
		check(bad ~ "." ~ payload ~ ".AAAA");
		// ペイロードと署名(署名を検証しない場合)
		foreach (token; [enc(hs) ~ "." ~ bad ~ ".AAAA", enc(hs) ~ "." ~ payload ~ "." ~ bad])
		{
			immutable buf = token ~ "AAAA";
			assertThrown!Base64Exception(JWTValue(buf[0 .. token.length], (ubyte[]).init), token);
		}
		foreach (alg, crv; ["ES256": "P-256", "ES256K": "P-256K"])
		{
			// 検証する前に復号する署名
			check(enc(format(es, alg, "")) ~ "." ~ payload ~ "." ~ bad);
			// 検証する前に復号する公開鍵。JSONではNUL文字をエスケープする
			immutable badJson = bad.replace("\0", `\u0000`);
			immutable good = Base64URLNoPadding.encode(new ubyte[32]).idup;
			check(enc(format(es, alg, format(jwk, crv, badJson, good))) ~ "." ~ payload ~ ".AAAA");
			check(enc(format(es, alg, format(jwk, crv, good, badJson))) ~ "." ~ payload ~ ".AAAA");
		}
	}
}

/*******************************************************************************
 * 
 */
void setValue(T)(ref JWTValue dat, string name, T val)
{
	dat._payload.setValue(name, val);
}

/*******************************************************************************
 * 
 */
T getValue(T)(in JWTValue dat, string name, lazy T defaultVal)
{
	return dat._payload.getValue(name, defaultVal);
}

@safe unittest
{
	auto jwt = JWTValue(JWTValue.Algorithm.HS256, "test");
	assert(jwt.type == "JWT");
	jwt = JWTValue("Test", JWTValue.Algorithm.HS256, "test", ["test": JSONValue("test")]);
	assert(jwt.type == "Test");
	assert(jwt.getValue("test", "x") == "test");
	jwt = JWTValue(JWTValue.Algorithm.HS256, "test", ["test": JSONValue("test")]);
	assert(jwt.type == "JWT");
	assert(jwt.getValue("test", "x") == "test");
	jwt = JWTValue(JWTValue.Algorithm.HS256, "test", JSONValue(["test": "test"]));
	assert(jwt.type == "JWT");
	assert(jwt.getValue("test", "x") == "test");
	jwt = JWTValue("Test", JWTValue.Algorithm.HS256, "test", JSONValue(["test": "test"]));
	assert(jwt.type == "Test");
	assert(jwt.getValue("test", "x") == "test");
	jwt = JWTValue("Test", JWTValue.Algorithm.HS256, "test");
	assert(jwt.type == "Test");
	assert(jwt.getValue("test", "x") == "x");
}


/*******************************************************************************
 * シリアライズ/デシリアライズ
 */
JWTValue serializeToJwt(T)(in T data, JWTValue.Algorithm algo, const(ubyte)[] key)
{
	auto ret = JWTValue(algo, key);
	ret._payload = serializeToJson(data);
	return ret;
}

/// ditto
JWTValue serializeToJwt(T)(in T data, JWTValue.Algorithm algo, const(char)[] key)
{
	import std.string: representation;
	return serializeToJwt(data, algo, key.representation);
}

/// ditto
JWTValue serializeToJwt(T)(in T data, const(ubyte)[] key)
{
	return serializeToJwt(data, JWTValue.Algorithm.HS256, key);
}

/// ditto
JWTValue serializeToJwt(T)(in T data, const(char)[] key)
{
	import std.string: representation;
	return serializeToJwt(data, key.representation);
}

/// ditto
string serializeToJwtString(T)(in T data, JWTValue.Algorithm algo, const(ubyte)[] key)
{
	return serializeToJwt(data, algo, key).toString();
}

/// ditto
string serializeToJwtString(T)(in T data, JWTValue.Algorithm algo, const(char)[] key)
{
	import std.string: representation;
	return serializeToJwtString(data, algo, key.representation);
}

/// ditto
string serializeToJwtString(T)(in T data, const(ubyte)[] key)
{
	return serializeToJwtString(data, JWTValue.Algorithm.HS256, key);
}

/// ditto
string serializeToJwtString(T)(in T data, const(char)[] key)
{
	import std.string: representation;
	return serializeToJwtString(data, key.representation);
}

/// ditto
void deserializeFromJwt(T)(ref T data, JWTValue jwt)
{
	deserializeFromJson(data, jwt._payload);
}

/// ditto
void deserializeFromJwtString(T)(ref T data, const(char)[] jwt, const(char)[] key)
{
	deserializeFromJson(data, JWTValue(jwt, key)._payload);
}


/// ditto
@system unittest
{
	import std.exception;
	static immutable testjwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9"
		~".eyJ0ZXN0a2V5IjoidGVzdHZhbHVlIn0"
		~".AXHSKa2ubvg6jMckkYaWgCXluhOamfFDk8y163X4DPs";
	
	struct Dat { string testkey; }
	auto dat = Dat("testvalue");
	
	auto jwt1 = serializeToJwt(dat, JWTValue.Algorithm.HS256, "testsecret");
	assert(jwt1.toString() == testjwt);
	auto jwt2 = serializeToJwt(dat, "testsecret");
	assert(jwt2.toString() == testjwt);
	assert(serializeToJwtString(dat, JWTValue.Algorithm.HS256, "testsecret") == testjwt);
	assert(serializeToJwtString(dat, "testsecret") == testjwt);
	
	Dat dat2;
	dat2.deserializeFromJwt(jwt1);
	assert(dat2 == dat);
	
	Dat dat3;
	dat3.deserializeFromJwtString(testjwt, "testsecret");
	assert(dat3 == dat);
}

// nullの参照とポインタは、jsonプロパティの有無によらずnullとして出力する
@system unittest
{
	static interface Shape { }
	static class Plain { int x = 5; }
	static class Conv
	{
		int x = 5;
		JSONValue json() const @property { return JSONValue(["x": x]); }
		void json(in JSONValue v) @property { x = cast(int)v["x"].integer; }
	}
	@kind("k") static class KindClass { int x; }
	static struct Node { int v; Node* next; }
	static struct Data
	{
		Plain c;
		Shape i;
		Conv conv;
		int* p;
		Node* n;
		SumType!(KindClass, int) st;
		TypeEnum!(Plain, Conv) te;
		@ignoreIf!(d => false) Conv conv2;
	}
	Data src;
	src.te = Plain.init;
	auto jv = serializeToJson(src);
	static foreach (name; ["c", "i", "conv", "p", "n", "st", "te", "conv2"])
		assert(jv[name].isNull, name);
	assert(serializeToJson(Plain.init).isNull);
	assert(serializeToJson(Conv.init).isNull);
	assert(serializeToJson([Plain.init])[0].isNull);
	assert(serializeToJson([Conv.init])[0].isNull);
	assert(["a": Conv.init].json["a"].isNull);
	jv.setValue("c", Conv.init);
	assert(jv["c"].isNull);
	jv = JSONValue(1);
	jv.setValue("c", Conv.init);
	assert(jv["c"].isNull);
}

// ポインタとクラスは、割り当て済みのインスタンスを読み書きする
@system unittest
{
	static class Plain { int x = 5; }
	static struct Node { int v; Node* next; }
	static struct Data { Plain c; int* p; Node* n; const(int)* cp; int last; }
	
	static assert(!__traits(compiles, serializeToJson((void*).init)));
	static assert(!__traits(compiles, serializeToJson((void function()).init)));
	
	auto src = Data(new Plain, new int(1), new Node(2, new Node(3)), new int(4), 6);
	src.c.x = 7;
	auto jv = serializeToJson(src);
	assert(jv["p"].integer == 1);
	assert(jv["cp"].integer == 4);
	assert(jv["n"]["next"]["v"].integer == 3);
	assert(jv["n"]["next"]["next"].isNull);
	
	// 割り当て済みのインスタンスへ、参照を変えずに読み込む
	auto dst = Data(new Plain, new int, new Node(0, new Node), null, 0);
	auto org = dst;
	dst.deserializeFromJson(jv);
	assert(dst.c is org.c && dst.p is org.p && dst.n is org.n);
	assert(dst.c.x == 7);
	assert(*dst.p == 1);
	assert(dst.n.v == 2);
	assert(dst.n.next.v == 3);
	assert(dst.cp is null);
	
	// 変換先がnullの場合はnullのままとし、続きを読む
	auto dst2 = deserializeFromJson!Data(jv);
	assert(dst2 == Data(null, null, null, null, 6));
	
	// 入力がnullの場合は、既にあるインスタンスを変更しない
	dst.deserializeFromJson(parseJSON(`{"c": null, "p": null, "n": null, "last": 8}`));
	assert(dst.c is org.c && dst.p is org.p && dst.n is org.n);
	assert(dst.c.x == 7);
	assert(*dst.p == 1);
	assert(dst.n.v == 2);
	assert(dst.last == 8);
}

// jsonプロパティを持つクラスは、参照がnullの場合に生成する
@system unittest
{
	static class Conv
	{
		int x = 5;
		JSONValue json() const @property { return JSONValue(["x": x]); }
		void json(in JSONValue v) @property { x = cast(int)v["x"].integer; }
	}
	static struct Data { Conv c; }
	assert(deserializeFromJson!Data(parseJSON(`{"c": {"x": 9}}`)).c.x == 9);
	assert(deserializeFromJson!Data(parseJSON(`{"c": null}`)).c is null);
}

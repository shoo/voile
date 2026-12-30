/*******************************************************************************
 * JSON5 data module
 * 
 * This module provides functionality for working with JSON5 (JavaScript Object Notation ver.5) data.
 * It includes definitions for various JSON5 data types, a builder for constructing JSON5 values,
 * and methods for converting between JSON5 and native D types.
 * 
 * By default, this module reads as much as possible and avoids reporting errors: a value that
 * cannot be read is left as its default value. To detect invalid text and values that do not match
 * the destination type, set `Json5Builder.strict` to `true`; an exception is then thrown.
 * Module-level functions such as `parseJson` and `deserializeFromJson` always use the default behavior.
 * 
 * See_Also: [specs.json5.org](https://spec.json5.org/)
 */
module voile.json5;

import std.sumtype, std.traits, std.exception, std.meta;
import std.format, std.conv, std.string;
import std.algorithm, std.range, std.array;
import std.typecons: Tuple, tuple, isTuple;
import std.json: StdJsonValue = JSONValue, StdJsonType = JSONType;
import voile.attr;
alias attr = voile.attr;

alias ignore      = voile.attr.ignore;
alias ignoreIf    = voile.attr.ignoreIf;
alias name        = voile.attr.name;
alias value       = voile.attr.value;
alias convertFrom = voile.attr.convertFrom;
alias convertTo   = voile.attr.convertTo;

//##############################################################################
//##### MARK: Attributes
//##############################################################################



private struct Kind
{
	string key;
	string value;
}

/*******************************************************************************
 * Kind attribute
 * 
 * Attribute used for serialization of SumType.
 * By adding this attribute to all aggregate types used in SumType, they become serializable.
 */
auto kind(string name, string value)
{
	return Kind(name, value);
}

/// ditto
auto kind(string value)
{
	return Kind("$type", value);
}

/// ditto
auto kind(string value)()
{
	return Kind("$type", value);
}

private enum hasKind(T) = hasUDA!(T, Kind);
private enum getKind(T) = getUDAs!(T, Kind)[0];


/*******************************************************************************
 * Attribute converting method
 */
auto converter(T1, T2)(void function(in T2, ref T1) @safe from, void function(in T1, ref T2) @safe to)
{
	alias FnFrom = typeof(from);
	alias FnTo   = typeof(to);
	static struct AttrConverter
	{
		FnFrom from;
		FnTo   to;
	}
	return AttrConverter(from, to);
}
/// ditto
auto converter(T1, T2)(T1 function(in T2) @safe from, T2 function(in T1) @safe to)
{
	alias FnFrom = typeof(from);
	alias FnTo   = typeof(to);
	static struct AttrConverter
	{
		FnFrom from;
		FnTo   to;
	}
	return AttrConverter(from, to);
}
/// ditto
auto converterString(T)(T function(string) @safe from, string function(in T) @safe to)
	=> converter!T(from, to);
/// ditto
alias convStr = converterString;
/// ditto
auto converterBinary(T)(T function(immutable(ubyte)[]) @safe from, immutable(ubyte)[] function(in T) @safe to)
	=> converter!T(from, to);
/// ditto
alias convBin = converterBinary;

/*******************************************************************************
 * Special conveter attributes
 */
auto converterSysTime() @safe
{
	import std.datetime;
	return convStr!SysTime(
		(src) @safe => SysTime.fromISOExtString(src),
		(src) @safe => src.toISOExtString());
}
/// ditto
auto converterDateTime() @safe
{
	import std.datetime;
	return convStr!DateTime(
		(src) @safe => DateTime.fromISOExtString(src),
		(src) @safe => src.toISOExtString());
}
/// ditto
auto converterDate() @safe
{
	import std.datetime;
	return convStr!Date(
		(src) @safe => Date.fromISOExtString(src),
		(src) @safe => src.toISOExtString());
}
/// ditto
auto converterTimeOfDay() @safe
{
	import std.datetime;
	return convStr!TimeOfDay(
		(src) @safe => TimeOfDay.fromISOExtString(src),
		(src) @safe => src.toISOExtString());
}
/// ditto
auto converterDuration()
{
	import core.time;
	return converter!(Duration, Json5Value)(
		(in Json5Value src, ref Duration dst) @safe { dst = src.get!long.hnsecs; },
		(in Duration src, ref Json5Value dst) @safe { dst = src.total!"hnsecs"(); });
}
/// ditto
auto converterUUID()
{
	import std.uuid;
	return convStr!UUID(
		src => UUID(src),
		src => src.toString());
}

///
enum CommentType
{
	line, block, trailing
}

private struct AttrJson5Comment
{
	string value;
	CommentType type;
}
private enum hasAttrJson5Comment(alias variable) = hasUDA!(variable, AttrJson5Comment);
private enum getAttrJson5Comments(alias variable) = getUDAs!(variable, AttrJson5Comment);
private enum getAttrJson5Comment(alias variable) = getAttrJson5Comment!variable[0];

/*******************************************************************************
 * Attribute of JSON5 Comment
 */
auto comment(string cmt, CommentType type = CommentType.line)
{
	return AttrJson5Comment(cmt, type);
}


private struct AttrJson5StringFormat
{
	bool singleQuoted;
}
private enum hasAttrJson5StringFormat(alias variable) = hasUDA!(variable, AttrJson5StringFormat);
private enum getAttrJson5StringFormat(alias variable) = getUDAs!(variable, AttrJson5StringFormat)[0];

/*******************************************************************************
 * Attribute of JSON5 string display format
 */
auto stringFormat(bool singleQuote = false)
{
	return AttrJson5StringFormat(singleQuote);
}
/// ditto
enum singleQuotedStr = stringFormat(true);


private struct AttrJson5IntegralFormat
{
	bool positiveSign;
	bool hex;
}
private enum hasAttrJson5IntegralFormat(alias variable) = hasUDA!(variable, AttrJson5IntegralFormat);
private enum getAttrJson5IntegralFormat(alias variable) = getUDAs!(variable, AttrJson5IntegralFormat)[0];

/*******************************************************************************
 * Attribute of JSON5 integral number display format
 */
auto integralFormat(bool positiveSign = false, bool hex = false)
{
	return AttrJson5IntegralFormat(positiveSign, hex);
}

private struct AttrJson5FloatingPointFormat
{
	bool leadingDecimalPoint;
	bool tailingDecimalPoint;
	bool positiveSign;
	bool withExponent;
	size_t precision;
}
private enum hasAttrJson5FloatingPointFormat(alias variable) = hasUDA!(variable, AttrJson5FloatingPointFormat);
private enum getAttrJson5FloatingPointFormat(alias variable) = getUDAs!(variable, AttrJson5FloatingPointFormat)[0];


/*******************************************************************************
 * Attribute of JSON5 floating point number display format
 */
auto floatingPointFormat(
	bool leadingDecimalPoint = false,
	bool tailingDecimalPoint = false,
	bool positiveSign = false,
	bool withExponent = false,
	size_t precision = 0)
{
	return AttrJson5FloatingPointFormat(
		leadingDecimalPoint, tailingDecimalPoint, positiveSign, withExponent, precision);
}

private struct AttrJson5ArrayFormat
{
	bool tailingComma;
	bool singleLine;
}
private enum hasAttrJson5ArrayFormat(alias variable) = hasUDA!(variable, AttrJson5ArrayFormat);
private enum getAttrJson5ArrayFormat(alias variable) = getUDAs!(variable, AttrJson5ArrayFormat)[0];

/*******************************************************************************
 * Attribute of JSON5 floating point number display format
 */
auto arrayFormat(bool tailingComma = false, bool singleLine = false)
{
	return AttrJson5ArrayFormat(tailingComma, singleLine);
}
/// ditto
enum singleLineAry = arrayFormat(false, true);

private struct AttrJson5ObjectFormat
{
	bool tailingComma;
	bool singleLine;
}
private enum hasAttrJson5ObjectFormat(alias variable) = hasUDA!(variable, AttrJson5ObjectFormat);
private enum getAttrJson5ObjectFormat(alias variable) = getUDAs!(variable, AttrJson5ObjectFormat)[0];

/*******************************************************************************
 * Attribute of JSON5 floating point number display format
 */
auto objectFormat(bool tailingComma = false, bool singleLine = false)
{
	return AttrJson5ObjectFormat(tailingComma, singleLine);
}
/// ditto
enum singleLineObj = objectFormat(false, true);


///
enum QuotedStyle
{
	doubleQuoted,
	unquoted,
	singleQuoted,
}

private struct AttrJson5KeyQuotedStyle
{
	QuotedStyle style;
}
private enum hasAttrJson5KeyQuotedStyle(alias variable) = hasUDA!(variable, AttrJson5KeyQuotedStyle);
private enum getAttrJson5KeyQuotedStyle(alias variable) = getUDAs!(variable, AttrJson5KeyQuotedStyle)[0];

/*******************************************************************************
 * Attribute of JSON5 integral number display format
 */
auto quotedKeyStyle(QuotedStyle style)
{
	return AttrJson5KeyQuotedStyle(style);
}
/// ditto
enum unquotedKey = quotedKeyStyle(QuotedStyle.unquoted);
/// ditto
enum singleQuotedKey = quotedKeyStyle(QuotedStyle.singleQuoted);


//##############################################################################
//##### MARK: Traits
//##############################################################################

/*******************************************************************************
 * Determines if the type is binary
 */
enum isBinary(T) = is(T == immutable(ubyte)[]);


private enum isArrayWithoutBinary(T) = isArray!T && !isBinary!T;

/*******************************************************************************
 * Determines if the Tuple can be serialized to JSON format
 * 
 * This template returns true if the type T meets the following conditions:
 * - T is a Tuple
 * - All members of the Tuple are serializable
 * 
 * Params:
 *      T = The type to check
 * Returns: true if T is a serializable tuple, false otherwise
 */
enum isSerializableTuple(T) = isTuple!T && allSatisfy!(isSerializable, T.Types);

/*******************************************************************************
 * Determines if the SumType can be serialized to JSON format
 * 
 * This template returns true if the type T meets the following conditions:
 * - T is a SumType
 * - All members of the SumType are serializable
 * - All members of the SumType have the @kind attribute if they are aggregate types
 * - There is at most one member of each of the following types:
 *   integral, floating point, boolean, string, binary, array, associative array
 * 
 * Params:
 *      T = The type to check
 * Returns: true if T is a serializable sum type, false otherwise
 */
enum isSerializableSumType(T) = isSumType!T
	&& allSatisfy!(isSerializable, T.Types)
	&& allSatisfy!(hasKind, Filter!(isAggregateType, T.Types))
	&& Filter!(isIntegral, T.Types).length <= 1
	&& Filter!(isFloatingPoint, T.Types).length <= 1
	&& Filter!(isBoolean, T.Types).length <= 1
	&& Filter!(isSomeString, T.Types).length <= 1
	&& Filter!(isBinary, T.Types).length <= 1
	&& Filter!(isAssociativeArray, T.Types).length <= 1;

/// ditto
@safe unittest
{
	@kind("test1") struct Test1 { int value; }
	@kind("test2") struct Test2 { int value; }
	alias ST1 = SumType!(Test1, Test2);
	static assert(allSatisfy!(hasKind, ST1.Types));
	static assert(allSatisfy!(isSerializable, ST1.Types));
	
	struct Test3 { int value; }
	alias ST2 = SumType!(Test1, Test2, Test3);
	static assert(!allSatisfy!(hasKind, ST2.Types));
	static assert(!isSerializableSumType!ST2);
	static assert(!isSerializableData!ST2);
	static assert(!isSerializable!ST2);
	
	alias ST3 = SumType!(int, ulong, string, immutable(ubyte)[]);
	static assert(!isSerializableSumType!ST3);
	static assert(!isSerializable!ST3);
}

private enum isJson5Value(T) = isInstanceOf!(JsonValue, T);
private alias builderOf(T) = TemplateArgsOf!(T, JsonValue)[0];

private template hasConvertJsonMethodA(T)
{
	static if (is(typeof(T.toJson)))
	{
		alias JsonValueT = ReturnType!(T.toJson);
		static if (isJson5Value!JsonValueT)
		{
			alias BuilderT = builderOf!JsonValueT;
			enum bool hasConvertJsonMethodA = is(typeof(T.toJson(lvalueOf!BuilderT)) == JsonValueT)
				&& is(typeof(T.fromJson(lvalueOf!JsonValueT)) == T);
		}
		else
		{
			enum bool hasConvertJsonMethodA = false;
		}
	}
	else
	{
		enum bool hasConvertJsonMethodA = false;
	}
}
private template hasConvertJsonMethodB(T)
{
	static if (is(typeof(T.toJson)))
	{
		alias JsonValueT = ReturnType!(T.toJson);
		static if (isJson5Value!JsonValueT)
		{
			alias BuilderT = builderOf!JsonValueT;
			enum bool hasConvertJsonMethodB = is(typeof(T.toJson()) == JsonValueT)
				&& is(typeof(T.fromJson(lvalueOf!JsonValueT)) == T);
		}
		else
		{
			enum bool hasConvertJsonMethodB = false;
		}
	}
	else
	{
		enum bool hasConvertJsonMethodB = false;
	}
}
private enum hasConvertJsonMethodC(T) = is(typeof(T.toJson()) == StdJsonValue)
	&& is(typeof(T.fromJson(lvalueOf!StdJsonValue)) == T);
private enum hasConvertJsonMethod(T) = hasConvertJsonMethodA!T || hasConvertJsonMethodB!T || hasConvertJsonMethodC!T;
private enum hasConvertJsonBinaryMethodA(T) = is(typeof(T.toBinary()) == immutable(ubyte)[])
	&& is(typeof(T.fromBinary((immutable(ubyte)[]).init)) == T);
private enum hasConvertJsonBinaryMethodB(T) = is(typeof(T.toRepresentation()) == immutable(ubyte)[])
	&& is(typeof(T.fromRepresentation((immutable(ubyte)[]).init)) == T);
private enum hasConvertJsonBinaryMethodC(T) = is(typeof(T.toRepresentation()) == string)
	&& is(typeof(T.fromRepresentation(string.init)) == T);
private enum hasConvertJsonBinaryMethod(T) = hasConvertJsonBinaryMethodA!T
	|| hasConvertJsonBinaryMethodB!T || hasConvertJsonBinaryMethodC!T;
private enum isSerializableData(T) = isIntegral!T
	|| isFloatingPoint!T
	|| isBoolean!T
	|| isSomeString!T
	|| isBinary!T
	|| isArray!T
	|| isAssociativeArray!T
	|| (isAggregateType!T
		&& !hasElaborateAssign!T
		&& !hasElaborateCopyConstructor!T
		&& !hasElaborateMove!T
		&& !hasElaborateDestructor!T
		&& !hasNested!T
		&& !isSumType!T)
	|| (isAggregateType!T && hasConvertJsonMethod!T)
	|| (isAggregateType!T && hasConvertJsonBinaryMethod!T);
private enum isAccessible(alias var) = __traits(getVisibility, var).startsWith("public", "export") != 0;

/*******************************************************************************
 * Checks if a given type is serializable to JSON format.
 *
 * This function determines whether a type can be serialized into the JSON (JavaScript Object Notation) format.
 * JSON is a binary data serialization format which aims to provide a more compact representation compared to JSON.
 *
 * Params:
 *   T = The type to check for serializability.
 *
 * Returns:
 *   bool - `true` if the type is serializable to JSON, `false` otherwise.
 */
template isSerializable(T)
{
	static if (isArray!T && !isBinary!T && !isSomeString!T)
		enum isSerializable = isSerializable!(ElementType!T);
	else static if (isAssociativeArray!T)
		enum isSerializable = isSerializable!(KeyType!T) && isSerializable!(ValueType!T);
	else static if (isSerializableSumType!T)
		enum isSerializable = true;
	else static if (isSerializableTuple!T)
		enum isSerializable = true;
	else static if (isPointer!T)
		enum isSerializable = isAggregateType!(PointerTarget!T) || isSerializable!(PointerTarget!T);
	else static if (isAggregateType!T && !isSumType!T && !isInstanceOf!(Tuple, T))
		enum isSerializable = () {
			bool ret = true;
			static foreach (var; Filter!(isAccessible, T.tupleof[]))
				ret &= hasIgnore!var || hasValue!var || isSerializable!(typeof(var));
			return ret;
		}();
	else
		enum isSerializable = isSerializableData!T;
}

//##############################################################################
//##### MARK: Default Allocator
//##############################################################################

/*******************************************************************************
 * 
 */
mixin template Json5DefaultAllocator()
{
	enum String: string { init = string.init }
	struct Dictionary(K, V)
	{
	private:
		struct Item
		{
			K key;
			V value;
		}
		Item[] items;
	public:
		///
		///
		ref inout(Item[]) byKeyValue() inout => items;
		auto prepend(K k, V v) => items = Item(k, v) ~ items;
		///
		auto append(K k, V v) => items ~= Item(k, v);
		///
		bool empty() const => items.length == 0;
		///
		size_t length() const => items.length;
		///
		inout(V)* opIn(K key) inout
		{
			foreach (ref item; items)
			{
				if (item.key == key)
					return &item.value;
			}
			return null;
		}
		///
		ref inout(Item) opIndex(size_t idx) inout => items[idx];
		///
		ref inout(V) opIndex(K key) inout
		{
			if (auto p = this.opIn(key))
				return *p;
			throw new Exception(format("Key '%s' not found", key));
		}
	}
	template Array(T) { enum Array: T[] { init = T[].init } }
	
	auto allocStr()() => String.init;
	auto allocStr()(string s) => cast(String)s;
	auto allocDic(K, V)() => Dictionary!(K, V).init;
	auto allocAry(T)() => Array!T.init;
	
	void clearAry(Ary)(ref Ary ary) @trusted { ary = null; }
	auto copyStr()(in String str) @trusted => cast(String)str[];
}



//##############################################################################
//##### MARK: - JsonValue
//##############################################################################

/*******************************************************************************
 * 
 */
static struct JsonValue(Builder)
{
	//##########################################################################
	//##### MARK: - - JsonTypes
	//##########################################################################
	///
	alias String = Builder.String;
	///
	alias Dictionary = Builder.Dictionary;
	///
	alias Array = Builder.Array;
	///
	static struct JsonString
	{
		///
		String value;
		///
		bool singleQuoted;
		
		///
		alias value this;
	}
	///
	static struct JsonInteger
	{
		///
		long value;
		///
		bool positiveSign;
		///
		bool hex;
		
		///
		alias value this;
	}
	///
	static struct JsonUInteger
	{
		///
		ulong value;
		///
		bool positiveSign;
		///
		bool hex;
		
		///
		alias value this;
	}
	///
	static struct JsonFloatingPoint
	{
		///
		double value;
		///
		bool leadingDecimalPoint;
		///
		bool tailingDecimalPoint;
		///
		bool positiveSign;
		///
		bool withExponent;
		///
		size_t precision;
		///
		alias value this;
	}
	///
	static struct JsonKey
	{
		///
		String value;
		/// ditto
		QuotedStyle quotedStyle;
		///
		bool opEquals(in JsonKey lhs) const
		{
			return value[] == lhs.value[];
		}
		///
		size_t toHash() const
		{
			return value[].hashOf();
		}
	}
	///
	static struct JsonObject
	{
		///
		Dictionary!(JsonKey, JsonValue) value;
		///
		bool tailingComma;
		///
		bool singleLine;
		
		///
		ref inout(Dictionary!(JsonKey, JsonValue).Item) opIndex()(size_t idx) inout => value[idx];
		///
		ref inout(JsonValue) opIndex()(string key) inout
		{
			foreach (ref itm; value.byKeyValue)
			{
				if (itm.key.value[] == key)
					return itm.value;
			}
			throw new Exception(format("Key '%s' not found", key));
		}
		
		///
		alias value this;
	}
	///
	static struct JsonArray
	{
		///
		Array!JsonValue value;
		///
		bool tailingComma;
		///
		bool singleLine;
		
		///
		alias value this;
	}
	///
	enum UndefinedValue { init }
	///
	alias JsonType = SumType!(
		UndefinedValue,
		JsonString,
		JsonInteger,
		JsonUInteger,
		JsonFloatingPoint,
		bool,
		JsonArray,
		JsonObject,
		typeof(null));
	
	///
	static struct LineComment
	{
		///
		String value;
		///
		alias value this;
	}
	
	///
	static struct BlockComment
	{
		///
		Array!String value;
		///
		alias value this;
	}
	
	///
	static enum TrailingComment: LineComment { init = LineComment.init }
	
	///
	alias Comment = SumType!(
		LineComment,
		BlockComment,
		TrailingComment);
	
	///
	enum Type: ubyte
	{
		undefined,
		string,
		integer,
		uinteger,
		floating,
		boolean,
		array,
		object,
		nullfied,
	}
private:
	ref inout(Dictionary!(JsonKey, JsonValue)) _reqObj() pure inout @trusted
	{
		enum idx = staticIndexOf!(JsonObject, JsonType.Types);
		return __traits(getMember, _instance, "storage").tupleof[idx].value;
	}
	ref inout(Array!JsonValue) _reqArray() pure inout @trusted
	{
		enum idx = staticIndexOf!(JsonArray, JsonType.Types);
		return __traits(getMember, _instance, "storage").tupleof[idx].value;
	}
	ref inout(String) _reqStr() pure inout @trusted
	{
		enum idx = staticIndexOf!(JsonString, JsonType.Types);
		return __traits(getMember, _instance, "storage").tupleof[idx].value;
	}
	// _reqで始まるメソッドは値の種類を確かめず、種類が違うと別の値の領域を読んでしまう。
	// デシリアライズでは、要素やメンバーを読む前に必ずこのメソッドで確認する。
	// nullとundefinedは「値なし」であり、種類の誤りではないため、strictでも例外にしない。
	bool _hasContents(bool strict, in Type[] expected...) const @safe
	{
		if (expected.canFind(type))
			return true;
		enforce(!strict || type == Type.nullfied || type == Type.undefined,
			format("Cannot deserialize: %-(%s or %) is required, but the value is %s", expected, type));
		return false;
	}
	void _assignInst(T)(T v) @trusted
	{
		_instance = v;
	}
	
	Array!Comment _comments;
	JsonType _instance;
	Builder* _builder;
	this(scope ref Builder builder) @system pure nothrow @nogc
	{
		_builder = &builder;
	}
public:
	//##########################################################################
	//##### MARK: - - Constructor/Destructor/Assign
	//##########################################################################
	/***************************************************************************
	 * 
	 */
	this(T)(T val, scope ref Builder builder) pure return @system
	{
		_builder = &builder;
		opAssign(val);
	}
	
	/***************************************************************************
	 * 
	 */
	~this() pure nothrow @nogc @safe
	{
		if (_builder)
			_builder.dispose(this);
	}
	
	/***************************************************************************
	 * Assign operator
	 */
	ref JsonValue opAssign(T)(T value) pure return @trusted
	{
		alias U = Unqual!T;
		static if (is(T == JsonValue))
		{
			_builder  = value._builder;
			_comments = value._comments;
			_instance = value._instance;
		}
		else static if (is(U == StdJsonValue))
		{
			switch (value.type)
			{
			case StdJsonType.integer:   _instance = JsonInteger(value.integer);                 break;
			case StdJsonType.uinteger:  _instance = JsonUInteger(value.uinteger);               break;
			case StdJsonType.float_:    _instance = JsonFloatingPoint(value.floating);          break;
			case StdJsonType.true_:     _instance = true;                                       break;
			case StdJsonType.false_:    _instance = false;                                      break;
			case StdJsonType.null_:     _instance = null;                                       break;
			case StdJsonType.string:    _instance = JsonString(_builder.allocStr(value.str));   break;
			case StdJsonType.array:
				auto ary = _builder.allocAry!JsonValue;
				foreach (ref elm; value.array)
					ary ~= JsonValue(elm, *_builder);
				_instance = JsonArray(ary);
				break;
			case StdJsonType.object:
				auto tmp = _builder.allocDic!(JsonKey, JsonValue);
				foreach (ref k, ref v; value.object)
					tmp.append(JsonKey(_builder.allocStr(k)), JsonValue(v, *_builder));
				_instance = JsonObject(tmp);
				break;
			default:                    _instance = UndefinedValue.init;                        break;
			}
		}
		else static if (is(U == string))
		{
			auto tmp = JsonString(_builder.allocStr());
			tmp.value ~= value;
			_instance = tmp;
		}
		else static if (isSomeString!U)
		{
			import std.utf;
			auto tmp = JsonString(_builder.allocStr());
			tmp.value ~= value.toUTF8();
			_instance = tmp;
		}
		else static if (isIntegral!U && isSigned!U)
			_instance = JsonInteger(value);
		else static if (isIntegral!U && isUnsigned!U)
			_instance = JsonUInteger(value);
		else static if (isFloatingPoint!U)
			_instance = JsonFloatingPoint(value);
		else static if (isBoolean!U)
			_instance = value;
		else static if (is(U == typeof(null)))
			_instance = null;
		else static if (isArray!T)
		{
			auto ary = _builder.allocAry!JsonValue;
			foreach (ref v; value)
				ary ~= JsonValue(v, *_builder);
			_instance = JsonArray(ary);
		}
		else static if (isAssociativeArray!T && is(KeyType!T == string))
		{
			auto tmp = _builder.allocDic!(JsonKey, JsonValue);
			foreach (ref k, ref v; value)
				tmp.append(JsonKey(cast(String)k), JsonValue(v, *_builder));
			_instance = JsonObject(tmp);
		}
		else static if (is(T == JsonString))
			_instance = value;
		else static if (is(U == JsonInteger))
			_instance = value;
		else static if (is(U == JsonUInteger))
			_instance = value;
		else static if (is(U == JsonFloatingPoint))
			_instance = value;
		else static if (is(T == JsonArray))
			_instance = value;
		else static if (is(T == JsonObject))
			_instance = value;
		else static assert(0);
		return this;
	}
	
	/***************************************************************************
	 * 
	 */
	Type type() const nothrow pure @nogc @trusted
	{
		return cast(Type)__traits(getMember, _instance, "tag");
	}
	
	//##########################################################################
	//##### MARK: - - Accessor
	//##########################################################################
	
	/***************************************************************************
	 * 
	 */
	ref inout(JsonString) asString() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.string, "Not a string type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.string];
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JsonInteger) asInteger() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.integer, "Not an integer number type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.integer];
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JsonUInteger) asUInteger() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.uinteger, "Not an unsigned integer number type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.uinteger];
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JsonFloatingPoint) asFloatingPoint() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.floating, "Not a floating point number type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.floating];
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(bool) asBoolean() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.floating, "Not a floating point number type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.boolean];
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JsonObject) asObject() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.object, "Not an object type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.object];
	}
	
	/***************************************************************************
	 * 
	 */
	ref inout(JsonArray) asArray() inout nothrow pure @nogc @trusted
	{
		assert(type == Type.array, "Not an array type");
		return __traits(getMember, _instance, "storage").tupleof[cast(size_t)Type.array];
	}
	
	/***************************************************************************
	 * Get value as the given type
	 * 
	 * If the type conversion is not possible, return the given default value (or T.init if not given).
	 */
	T get(T)(lazy T defaultValue = T.init) inout @safe
	{
		try
		{
			static if (is(T == string))
			{
				return _instance.match!(
					(in JsonString val) => val.value,
					(in _) => defaultValue);
			}
			else static if (isIntegral!T && isSigned!T)
			{
				return _instance.match!(
					(in JsonInteger val) => cast(T)val.value,
					(in JsonUInteger val) => cast(T)val.value,
					(in JsonFloatingPoint val) => cast(T)val.value,
					(in _) => defaultValue);
			}
			else static if (isIntegral!T && isUnsigned!T)
			{
				return _instance.match!(
					(in JsonUInteger val) => cast(T)val.value,
					(in JsonInteger val) => cast(T)val.value,
					(in JsonFloatingPoint val) => cast(T)val.value,
					(in _) => defaultValue);
			}
			else static if (isFloatingPoint!T)
			{
				return _instance.match!(
					(in JsonFloatingPoint val) => cast(T)val.value,
					(in JsonInteger val) => cast(T)val.value,
					(in JsonUInteger val) => cast(T)val.value,
					(in _) => defaultValue);
			}
			else static if (isBoolean!T)
			{
				return _instance.match!(
					(in bool val) => val,
					(in JsonInteger val) => val.value != 0,
					(in JsonUInteger val) => val.value != 0,
					(in JsonString val) => val.value != "",
					(in _) => defaultValue);
			}
			else static if (is(T == typeof(null)))
			{
				return _instance.match!(
					(in JsonString val) => val.value.length == 0 ? null : defaultValue,
					(in JsonArray val) => val.value.length == 0 ? null : defaultValue,
					(in JsonObject val) => val.value.byKeyValue.empty ? null : defaultValue,
					(in _) => defaultValue);
			}
			else static if (isDynamicArray!T)
			{
				return _instance.match!(
					(in JsonArray val) {
						T ret;
						foreach (ref elm; val.value)
							ret ~= elm.get!(ElementType!T)();
						return ret;
					},
					(in _) => defaultValue);
			}
			else static if (isAssociativeArray!T && is(KeyType!T == string))
			{
				return _instance.match!(
					(in JsonObject val) {
						T ret;
						foreach (ref kv; val.value.byKeyValue)
							ret[kv.key.value] = kv.value.get!(ValueType!T)();
						return ret;
					},
					(in _) => defaultValue);
			}
			else static if (is(T == JsonString))
				return _instance.match!(
					(in JsonString val) => val,
					(in _) => defaultValue);
			else static if (is(T == JsonInteger))
				return _instance.match!(
					(in JsonInteger val) => val,
					(in _) => defaultValue);
			else static if (is(T == JsonUInteger))
				return _instance.match!(
					(in JsonUInteger val) => val,
					(in _) => defaultValue);
			else static if (is(T == JsonFloatingPoint))
				return _instance.match!(
					(in JsonFloatingPoint val) => val,
					(in _) => defaultValue);
			else static if (is(T == JsonArray))
				return _instance.match!(
					(in JsonArray val) => val,
					(in _) => defaultValue);
			else static if (is(T == JsonObject))
				return _instance.match!(
					(in JsonObject val) => val,
					(in _) => defaultValue);
			else static assert(0);
		}
		catch (Exception e1)
		{
			try return defaultValue;
			catch (Exception e2)
				assert(0);
		}
		return T.init;
	}
	/// ditto
	T getValue(T)(string key, lazy T defaultValue = T.init) inout @safe
	{
		assert(type == Type.object, "Not an object type");
		try
		{
			foreach (ref kv; _reqObj.byKeyValue)
			{
				if (kv.key.value[] == key)
					return kv.value.get!T(defaultValue);
			}
			return defaultValue;
		}
		catch (Exception e)
		{
			try return defaultValue;
			catch (Exception e2)
				return T.init;
		}
		assert(0);
	}
	/// ditto
	T getElement(T)(size_t idx, lazy T defaultValue = T.init) inout @safe
	{
		assert(type == Type.array, "Not an array type");
		try
		{
			if (idx < _reqArray.length)
				return _reqArray[idx].get!T(defaultValue);
			return defaultValue;
		}
		catch (Exception e)
		{
			try return defaultValue;
			catch (Exception e2)
				return T.init;
		}
		assert(0);
	}
	
	/***************************************************************************
	 * Get number of comments
	 */
	size_t getCommentLength() const @safe
	{
		return _comments.length;
	}
	
	/***************************************************************************
	 * Add a line comment/block comment/trailing comment
	 */
	void addComment(in char[] comment, CommentType type = CommentType.line)
	{
		final switch (type)
		{
		case CommentType.line:
			addLineComment(comment);
			break;
		case CommentType.block:
			addBlockComment(comment);
			break;
		case CommentType.trailing:
			addTrailingComment(comment);
			break;
		}
	}
	/// ditto
	void addLineComment(in char[] comment) @safe
	{
		auto c = _builder.allocStr();
		c ~= comment;
		_comments ~= JsonValue.Comment(JsonValue.LineComment(c));
	}
	/// ditto
	void addBlockComment(in char[] comment) @safe
	{
		return addBlockComment(comment.splitLines());
	}
	/// ditto
	void addBlockComment(in const(char)[][] commentLines) @safe
	{
		auto blkComment = _builder.allocAry!String;
		foreach (line; commentLines)
		{
			auto c = _builder.allocStr();
			c ~= line;
			blkComment ~= c;
		}
		_comments ~= JsonValue.Comment(JsonValue.BlockComment(blkComment));
	}
	/// ditto
	void addTrailingComment(in char[] comment) @safe
	{
		auto c = _builder.allocStr();
		c ~= comment;
		_comments ~= JsonValue.Comment(JsonValue.TrailingComment(c));
	}
	
	/***************************************************************************
	 * Clear all comments
	 */
	void clearComment() @safe
	{
		_builder.clearAry(_comments);
	}
	
	/***************************************************************************
	 * Check if the comment at the given index is a line comment/block/trailing comment
	 */
	bool isLineComment(size_t idx) const @trusted
	{
		assert(idx < _comments.length, "Comment index out of range");
		return __traits(getMember, _comments[idx], "tag") == 0;
	}
	/// ditto
	bool isBlockComment(size_t idx) const @trusted
	{
		assert(idx < _comments.length, "Comment index out of range");
		return __traits(getMember, _comments[idx], "tag") == 1;
	}
	/// ditto
	bool isTrailingComment(size_t idx) const @trusted
	{
		assert(idx + 1 == _comments.length, "Trailing comment index must be the last one");
		return __traits(getMember, _comments[idx], "tag") == 2;
	}
	/// ditto
	bool hasTrailingComment() const @safe
	{
		if (_comments.length == 0)
			return false;
		return isTrailingComment(size_t(_comments.length) - 1);
	}
	
	/***************************************************************************
	 * Reference comment as a line comment
	 */
	ref inout(LineComment) asLineComment(size_t index) inout @trusted
	{
		assert(index < _comments.length, "Comment index out of range");
		assert(isLineComment(index));
		return __traits(getMember, _comments[index], "storage").tupleof[0];
	}
	
	/***************************************************************************
	 * Reference comment as a block comment
	 */
	ref inout(BlockComment) asBlockComment(size_t index) inout @trusted
	{
		assert(index < _comments.length, "Comment index out of range");
		assert(isBlockComment(index));
		return __traits(getMember, _comments[index], "storage").tupleof[1];
	}
	
	/***************************************************************************
	 * Reference comment as a block comment
	 */
	ref inout(TrailingComment) asTrailingComment(size_t index) inout @trusted
	{
		assert(index + 1 == _comments.length, "Trailing comment index must be the last one");
		assert(isTrailingComment(index));
		return __traits(getMember, _comments[index], "storage").tupleof[2];
	}
	
	/***************************************************************************
	 * Get all comments as a single string
	 */
	string getComment(size_t index) const @safe
	{
		auto app = appender!(const(char)[][])();
		_comments[index].match!(
			(ref const(LineComment) line) => app ~= line.value[],
			(ref const(BlockComment) lines) {
				if (lines.value.length == 0)
					return;
				foreach (index, line; lines[])
				{
					if (index == 0)
					{
						if (line[].length == 0)
							continue;
					}
					if (index == size_t(lines.value.length) - 1)
					{
						auto tmp = line[].stripRight();
						if (tmp.length == 0)
							continue;
						app ~= tmp;
					}
					else
					{
						app ~= line[];
					}
				}
			},
			(ref const(TrailingComment) line) => app ~= line.value[]);
		return join((() @trusted => cast(string[])app.data)(), "\n").outdent;
	}
	/// ditto
	string getComments() const @safe
	{
		auto app = appender!(const(char)[][])();
		foreach (ref c; _comments[])
		{
			c.match!(
				(ref const(LineComment) line) => app ~= line.value[],
				(ref const(BlockComment) lines) {
					foreach (index, line; lines.value[])
					{
						if (index == 0)
						{
							if (line[].length == 0)
								continue;
						}
						if (index == size_t(lines.value.length) - 1)
						{
							auto tmp = line[].stripRight();
							if (tmp.length == 0)
								continue;
							app ~= tmp;
						}
						else
						{
							app ~= line[];
						}
					}
				},
				(ref const(TrailingComment) line) => app ~= line.value[]);
		}
		return join((() @trusted => cast(string[])app.data)(), "\n").outdent;
	}
	
	/***************************************************************************
	 * 
	 */
	StdJsonValue toStdJson() const @safe
	{
		StdJsonValue ret;
		_instance.match!(
			(ref const(UndefinedValue) val) @trusted { },
			(ref const(JsonString) val) @trusted { ret = StdJsonValue(val.value); },
			(ref const(JsonInteger) val) @trusted { ret = StdJsonValue(val.value); },
			(ref const(JsonUInteger) val) @trusted { ret = StdJsonValue(val.value); },
			(ref const(JsonFloatingPoint) val) @trusted { ret = StdJsonValue(val.value); },
			(ref const(bool) val) @trusted { ret = StdJsonValue(val); },
			(ref const(JsonArray) val) @trusted {
				ret = StdJsonValue.emptyArray;
				foreach (i, ref e; val.value[])
					ret.array ~= e.toStdJson();
			},
			(ref const(JsonObject) val) @trusted {
				ret = StdJsonValue.emptyObject;
				foreach (i, ref itm; val.value.byKeyValue)
					ret.object[itm.key.value] = itm.value.toStdJson();
			},
			(ref const(typeof(null)) val) @trusted { ret = StdJsonValue(null); });
		return ret;
	}
}

//##############################################################################
//##### MARK: Builder
//##############################################################################

/*******************************************************************************
 * 
 */
struct Json5BuilderImpl(alias allocator = Json5DefaultAllocator)
{
private:
	mixin Json5DefaultAllocator!();
	///
	alias Json5Builder = Json5BuilderImpl;
public:
	//##########################################################################
	//##### MARK: - - Builder Types
	//##########################################################################
	///
	alias JsonValue = .JsonValue!Json5Builder;
	///
	alias JsonType = JsonValue.Type;
	/// ditto
	alias JsonKey = JsonValue.JsonKey;
	/// ditto
	alias JsonString = JsonValue.JsonString;
	/// ditto
	alias JsonInteger = JsonValue.JsonInteger;
	/// ditto
	alias JsonUInteger = JsonValue.JsonUInteger;
	/// ditto
	alias JsonBoolean = bool;
	/// ditto
	alias JsonNullType = typeof(null);
	/// ditto
	alias JsonFloatingPoint = JsonValue.JsonFloatingPoint;
	/// ditto
	alias JsonObject = JsonValue.JsonObject;
	/// ditto
	alias JsonArray = JsonValue.JsonArray;
	
	//##########################################################################
	//##### MARK: - - Builder Options
	//##########################################################################
	
	/***************************************************************************
	 * 不正な入力や、変換先の型に合わない値をエラーにするかどうか
	 * 
	 * `false`(既定)の場合は、不正な入力でも読める範囲をなるべく読み、読めない値は規定値とする。
	 * `true` の場合は、`parse` が次のような入力で例外を投げる。
	 * - 値がない、または値の後ろに空白とコメント以外がある
	 * - オブジェクト、配列、文字列、ブロックコメントが閉じていない
	 * - 数値の小数点が2つ以上ある、または先頭に余分な `0` がある
	 * - 文字列にエスケープしていない改行や、JSON5で禁止されたエスケープがある
	 * - 引用符のないキーが数字で始まる
	 * - ブロックコメントが入れ子になっている
	 * 
	 * キーの重複はJSON5の文法で禁止されていないため、エラーにしない。
	 * 
	 * また、`deserialize` は、値の種類が変換先の型と合わない場合に例外を投げる。
	 * 値が変換先の型の範囲に収まるかどうかは確かめない。
	 */
	bool strict = false;
	
	//##########################################################################
	//##### MARK: - - Builder Factory
	//##########################################################################
	
	/***************************************************************************
	 * Create a JsonValue from a given value.
	 */
	JsonValue make(T)(T v) @trusted
	{
		return JsonValue(v, this);
	}
	
	/***************************************************************************
	 * Dispose the given JsonValue
	 */
	void dispose(ref JsonValue v) pure nothrow @nogc @safe
	{
		cast(void)v;
	}
	
	/***************************************************************************
	 * Create a JsonValue of null.
	 */
	JsonValue undefinedValue() pure nothrow @trusted
	{
		return JsonValue(this);
	}
	
	/***************************************************************************
	 * Create a JsonValue of empty array.
	 */
	JsonValue emptyArray() pure nothrow @trusted
	{
		return JsonValue(JsonValue.JsonArray.init, this);
	}
	
	/***************************************************************************
	 * Create a JsonValue of empty object.
	 */
	JsonValue emptyObject() pure nothrow @trusted
	{
		return JsonValue(JsonValue.JsonObject.init, this);
	}
	
	/***************************************************************************
	 * Create a JsonValue of null.
	 */
	JsonValue nullValue() pure nothrow @trusted
	{
		return JsonValue(null, this);
	}
	
	/***************************************************************************
	 * Deep copy
	 */
	JsonValue deepCopy(in JsonValue src) pure nothrow @safe
	{
		auto ret = src._instance.match!(
			(ref const(JsonArray) ary) @trusted
			{
				auto dst = allocAry!JsonValue;
				foreach (ref e; ary[])
					dst ~= deepCopy(e);
				return JsonValue(JsonArray(dst, ary.tailingComma, ary.singleLine), this);
			},
			(ref const(JsonObject) obj) @trusted
			{
				auto dst = allocDic!(JsonKey, JsonValue);
				foreach (ref e; obj.byKeyValue)
					dst.append(JsonKey(copyStr(e.key.value), e.key.quotedStyle), deepCopy(e.value));
				return JsonValue(JsonObject(dst), this);
			},
			(ref const(JsonString) str) @trusted => JsonValue(JsonString(copyStr(str), str.singleQuoted), this),
			(ref const(JsonUInteger) num) @trusted => JsonValue(num, this),
			(ref const(JsonInteger) num) @trusted => JsonValue(num, this),
			(ref const(JsonFloatingPoint) num) @trusted => JsonValue(num, this),
			(ref const(JsonBoolean) b) @trusted => JsonValue(b, this),
			(ref const(JsonNullType) n) @trusted => JsonValue(cast()n, this),
			(ref const(JsonValue.UndefinedValue) _) @trusted => undefinedValue()
		);
		alias Comment         = JsonValue.Comment;
		alias LineComment     = JsonValue.LineComment;
		alias BlockComment    = JsonValue.BlockComment;
		alias TrailingComment = JsonValue.TrailingComment;
		ret._comments = allocAry!Comment();
		foreach (ref comment; src._comments[])
		{
			ret._comments ~= comment.match!(
				(ref const(LineComment) c) => Comment(LineComment(copyStr(c.value))),
				(ref const(BlockComment) bc){
					BlockComment tmp;
					foreach (ref c; bc.value[])
						tmp.value ~= copyStr(c);
					return Comment(bc);
				},
				(ref const(TrailingComment) c) => Comment(TrailingComment(copyStr(c.value))),
			);
		}
		return ret;
	}
	
	//##########################################################################
	//##### MARK: - - JSON Perser
	//##########################################################################
	
	// 読み終えた範囲の分だけ、エラーメッセージ用の行と列を進める
	private static void advancePosition(in char[] consumed, ref size_t line, ref size_t col) @safe pure nothrow @nogc
	{
		foreach (i, c; consumed)
		{
			if (c == '\r' && i + 1 < consumed.length && consumed[i + 1] == '\n')
			{
				// CRLFは1つの改行なので、LFの側で数える
				continue;
			}
			if (c == '\n' || c == '\r')
			{
				line++;
				col = 1;
			}
			else
			{
				col++;
			}
		}
	}
	
	// 先頭にある空白1文字のバイト数を返す。空白でない場合は0を返す。
	// LFとCRは、行番号を進める必要があるため含めない
	private static size_t whitespaceLength(in char[] src) @safe pure nothrow @nogc
	{
		import std.typecons: Yes;
		import std.uni: isSpace;
		import std.utf: decodeFront;
		if (src.length == 0)
			return 0;
		// 大半を占めるASCIIは、デコードせずに判定する
		if (src[0] < 0x80)
			return src[0].among(' ', '\t', '\v', '\f') ? 1 : 0;
		const(char)[] rest = src;
		size_t len;
		// 不正なUTF-8はU+FFFDになり、空白とは判定されない
		const c = rest.decodeFront!(Yes.useReplacementDchar)(len);
		return c.isSpace || c.among('\u2028', '\u2029', '\uFEFF') ? len : 0;
	}
	
	// strictの場合に、JSON5で禁止されたエスケープを検査する。srcはバックスラッシュの次の文字から始まる
	private void enforceEscape(in char[] src) const @safe
	{
		import std.ascii: isDigit, isHexDigit;
		if (!strict)
			return;
		enforce(src[0] < '1' || src[0] > '9', "Invalid escape sequence: Digits are not allowed");
		enforce(src[0] != '0' || src.length < 2 || !isDigit(src[1]),
			"Invalid escape sequence: Octal escapes are not allowed");
		enforce(src[0] != 'x' || (src.length > 2 && isHexDigit(src[1]) && isHexDigit(src[2])),
			"Invalid escape sequence: Two hex digits are required after `\\x`");
	}
	
	private size_t parseStringImpl(ref JsonValue.JsonString dst, in char[] src,
		ref size_t line, ref size_t col) @safe
	{
		// JSON5 double-quoted string parser
		assert(src.length > 0 && src[0] == '"', "Invalid source string");
		size_t i = 1;
		bool closed = false;
		auto str = allocStr();
		
		while (i < src.length)
		{
			char c = src[i];
			if (c == '"')
			{
				i++;
				closed = true;
				break;
			}
			else if (c == '\\')
			{
				i++;
				enforce(i < src.length, "Unexpected end after escape");
				enforceEscape(src[i .. $]);
				c = src[i];
				switch (c)
				{
				case '"':  str ~= '"';  break;
				case '\\': str ~= '\\'; break;
				case '/':  str ~= '/';  break;
				case 'b':  str ~= '\b'; break;
				case 'f':  str ~= '\f'; break;
				case 'n':  str ~= '\n'; break;
				case 'r':  str ~= '\r'; break;
				case 't':  str ~= '\t'; break;
				case 'v':  str ~= '\v'; break;
				case '0':  str ~= '\0'; break;
				case 'u':
					import std.utf: encode;
					enforce(i + 4 < src.length, "Incomplete unicode escape");
					auto unichar = cast(dchar)to!int(src[i+1 .. i+5], 16);
					char[4] unistrbuf;
					str ~= unistrbuf[0..encode(unistrbuf, unichar)];
					i += 4;
					break;
				case '\n', '\r':
					// Line continuation, skip
					if (c == '\r' && i + 1 < src.length && src[i+1] == '\n')
						i++;
					break;
				default:
					str ~= c;
				}
			}
			else if (c == '\n' || c == '\r')
			{
				enforce(!strict, "Unescaped line break in string");
				if (c == '\r' && i + 1 < src.length && src[i+1] == '\n')
					i++;
				str ~= '\n';
			}
			else
			{
				str ~= c;
			}
			i++;
		}
		enforce(!strict || closed, "Unterminated string");
		advancePosition(src[0 .. i], line, col);
		dst = JsonValue.JsonString(str, false);
		return i;
	}

	private size_t parseStringSingleQuoteImpl(ref JsonValue.JsonString dst, in char[] src,
		ref size_t line, ref size_t col) @safe
	{
		// JSON5 single-quoted string parser
		assert(src.length > 0 && src[0] == '\'', "Invalid source string");
		size_t i = 1;
		bool closed = false;
		auto str = allocStr();
		
		while (i < src.length)
		{
			char c = src[i];
			if (c == '\'')
			{
				i++;
				closed = true;
				break;
			}
			else if (c == '\\')
			{
				i++;
				enforce(i < src.length, "Unexpected end after escape");
				enforceEscape(src[i .. $]);
				c = src[i];
				switch (c)
				{
				case '\'': str ~= '\''; break;
				case '\\': str ~= '\\'; break;
				case '/':  str ~= '/';  break;
				case 'b':  str ~= '\b'; break;
				case 'f':  str ~= '\f'; break;
				case 'n':  str ~= '\n'; break;
				case 'r':  str ~= '\r'; break;
				case 't':  str ~= '\t'; break;
				case 'v':  str ~= '\v'; break;
				case '0':  str ~= '\0'; break;
				case 'u':
					import std.utf: encode;
					enforce(i + 4 < src.length, "Incomplete unicode escape");
					auto unichar = cast(dchar)to!int(src[i+1 .. i+5], 16);
					char[4] unistrbuf;
					str ~= unistrbuf[0..encode(unistrbuf, unichar)];
					i += 4;
					break;
				case '\n', '\r':
					if (c == '\r' && i + 1 < src.length && src[i+1] == '\n')
						i++;
					break;
				default:
					str ~= c;
				}
			}
			else if (c == '\n' || c == '\r')
			{
				enforce(!strict, "Unescaped line break in string");
				if (c == '\r' && i + 1 < src.length && src[i+1] == '\n')
					i++;
				str ~= '\n';
			}
			else
			{
				str ~= c;
			}
			i++;
		}
		enforce(!strict || closed, "Unterminated string");
		advancePosition(src[0 .. i], line, col);
		dst = JsonValue.JsonString(str, true);
		return i;
	}
	private size_t parseNumberImpl(ref JsonValue dst, in char[] src) @safe
	{
		import std.ascii: isDigit, isHexDigit;
		
		size_t originalIndex = 0;
		size_t index = 0;
		bool hasDecimal = false;
		bool hasExponent = false;
		bool leadingDecimal = false;
		bool trailingDecimal = false;
		assert(index < src.length, "Empty source string");
		
		// Handle sign
		const isNegative = src[index] == '-';
		if (src[index] == '+' || src[index] == '-')
			index++;
		
		// NaN・Infinity解析
		const isNaNLiteral = src[index .. $].startsWith("NaN");
		if (isNaNLiteral || src[index .. $].startsWith("Infinity"))
		{
			const absValue = isNaNLiteral ? double.nan : double.infinity;
			auto val = JsonValue.JsonFloatingPoint(isNegative ? -absValue : absValue);
			val.positiveSign = src[originalIndex] == '+';
			dst._assignInst(val);
			return index + (isNaNLiteral ? "NaN".length : "Infinity".length);
		}
		
		// 16進数解析
		if (index + 1 < src.length && src[index] == '0' && (src[index + 1] == 'x' || src[index + 1] == 'X'))
		{
			index += 2;
			
			size_t start_index = index;
			while (index < src.length && isHexDigit(src[index]))
				index++;
			enforce(index != start_index, "Invalid value: No hex digits found.");
			
			auto hex_str = src[start_index .. index];
			enforce(hex_str.length <= 16, "Hex number too large");
			
			auto hex_value = std.conv.parse!ulong(hex_str, 16);
			if (isNegative)
			{
				// long.minの絶対値はlongで表せないため、符号なしのまま範囲を検査して反転する
				enforce(hex_value <= 0x8000_0000_0000_0000UL, "Invalid value: Negative number too large");
				auto hexVal = JsonValue.JsonInteger(cast(long)(0 - hex_value));
				hexVal.hex = true;
				dst._assignInst(hexVal);
			}
			else if (hex_value <= long.max)
			{
				auto hexVal = JsonValue.JsonInteger(cast(long)hex_value);
				hexVal.hex = true;
				hexVal.positiveSign = src[originalIndex] == '+';
				dst._assignInst(hexVal);
			}
			else
			{
				auto hexVal = JsonValue.JsonUInteger(cast(long)hex_value);
				hexVal.hex = true;
				hexVal.positiveSign = src[originalIndex] == '+';
				dst._assignInst(hexVal);
			}
			return index;
		}
		// 10進数解析
		size_t start_index = index;
		size_t decimal_pos = 0;
		size_t precision = 0;
		
		if (index < src.length && src[index] == '.')
			leadingDecimal = true;
		while (index < src.length)
		{
			if (isDigit(src[index]))
			{
				index++;
				// Count digits after decimal
				if (hasDecimal)
					precision++;
			}
			else if (src[index] == '.')
			{
				enforce(!hasExponent, "Invalid value: Multiple decimal points.");
				enforce(!strict || !hasDecimal, "Invalid value: Multiple decimal points.");
				hasDecimal = true;
				decimal_pos = index;
				index++;
				// Reset precision after decimal
				precision = 0;
			}
			else if (src[index] == 'e' || src[index] == 'E')
			{
				enforce(!hasExponent, "Invalid value: Multiple exponents.");
				hasExponent = true;
				index++;
				// Check for sign after exponent
				if (index < src.length && (src[index] == '+' || src[index] == '-'))
					index++;
				size_t exp_digits_start = index;
				while (index < src.length && isDigit(src[index]))
					index++;
				enforce(index != exp_digits_start, "Invalid value: No digits after exponent.");
				// Exponent implies not a trailing decimal point
				trailingDecimal = false;
				// 有効桁数を計算
				if (hasDecimal) {
					precision = index - decimal_pos - 1;
					// 小数点の後に指数部があれば、その分は除外
					if (hasExponent)
						precision = exp_digits_start - decimal_pos - 1;
				}
				// Stop parsing number part after exponent
				break;
			}
			else
			{
				trailingDecimal = hasDecimal && index == decimal_pos + 1;
				break;
			}
		}
		
		enforce(index != start_index, "Invalid value: No digits found at all");
		
		auto num_str = src[start_index .. index];
		enforce(!strict || num_str.length < 2 || num_str[0] != '0' || !isDigit(num_str[1]),
			"Invalid value: Leading zeros are not allowed.");
		if (hasDecimal || hasExponent)
		{
			const fpValue = std.conv.parse!double(num_str);
			auto val = JsonValue.JsonFloatingPoint(isNegative ? -fpValue : fpValue);
			val.leadingDecimalPoint = leadingDecimal;
			val.tailingDecimalPoint = trailingDecimal;
			val.withExponent = hasExponent;
			val.precision = precision;
			val.positiveSign = src[originalIndex] == '+';
			dst._assignInst(val);
		}
		else
		{
			if (isNegative)
			{
				enforce(num_str.length <= 19, "Invalid value: Negative number too large");
				// long.minの絶対値はlongで表せないため、符号を含めて変換する
				auto signedStr = src[originalIndex .. index];
				dst._assignInst(JsonValue.JsonInteger(std.conv.parse!long(signedStr)));
			}
			else
			{
				enforce(num_str.length <= 20, "Invalid value: Number too large");
				auto num_value = std.conv.parse!ulong(num_str);
				if (num_value <= long.max)
				{
					auto val = JsonValue.JsonInteger(cast(long)num_value);
					val.hex = false;
					val.positiveSign = src[originalIndex] == '+';
					dst._assignInst(val);
				}
				else
				{
					auto val = JsonValue.JsonUInteger(num_value);
					val.hex = false;
					val.positiveSign = src[originalIndex] == '+';
					dst._assignInst(val);
				}
			}
		}
		return index;
	}
	
	private size_t parseLineCommentImpl(ref JsonValue.LineComment dst, in char[] src) @safe
	{
		// Parse JSON5 line comment starting with `//`
		assert(src.length >= 2 && src[0] == '/' && src[1] == '/', "Invalid line comment");
		
		size_t i = 2;
		auto comment = allocStr();
		while (i < src.length)
		{
			char c = src[i];
			if (c == '\n' || c == '\r')
				break;
			comment ~= c;
			i++;
		}
		dst.value = comment;
		return i;
	}
	
	private size_t parseBlockCommentImpl(ref JsonValue.BlockComment dst, in char[] src,
		ref size_t line, ref size_t col) @safe
	{
		// Parse JSON5 block comment starting with `/*`
		assert(src.length >= 2 && src[0] == '/' && src[1] == '*', "Invalid block comment");
		
		size_t index = 2;
		bool closed = false;
		auto commentLines = allocAry!String;
		auto currentLine = allocStr();
		
		while (index < src.length)
		{
			char c = src[index];
			// Check for end of block comment
			if (c == '*' && index + 1 < src.length && src[index + 1] == '/')
			{
				index += 2;
				closed = true;
				break;
			}
			else if (!strict && c == '/' && index + 1 < src.length && src[index + 1] == '*')
			{
				// Nested block comment
				JsonValue.BlockComment nested;
				// 位置は外側のコメントの終端でまとめて進めるため、ここでは反映しない
				size_t dummyLine, dummyCol;
				size_t parsedLen = parseBlockCommentImpl(nested, src[index..$], dummyLine, dummyCol);
				enforce(parsedLen > 0,
					format("Failed to parse nested block comment at index %d (line = %d, column = %d)",
					index, line, col));
				auto nestedLiens = src[index .. index + parsedLen].splitLines;
				foreach (ref l; nestedLiens[0..$ - 1])
				{
					currentLine ~= l;
					commentLines ~= currentLine;
					currentLine = allocStr();
				}
				currentLine ~= nestedLiens[$ - 1];
				index += parsedLen;
				assert(index >= 4 && src[index - 2] == '*' && src[index - 1] == '/',
					"Nested block comment did not end properly");
			}
			else if (c == '\n' || c == '\r')
			{
				commentLines ~= currentLine;
				currentLine = allocStr();
				if (c == '\r' && index + 1 < src.length && src[index + 1] == '\n')
					index++;
			}
			else
			{
				currentLine ~= c;
			}
			index++;
		}
		enforce(!strict || closed, "Unterminated block comment");
		commentLines ~= currentLine;
		advancePosition(src[0 .. index], line, col);
		dst.value = commentLines;
		return index;
	}
	
	private size_t parseTrailingCommentImpl(ref JsonValue.TrailingComment dst, in char[] src) @safe
	{
		// Parse JSON5 trailing comment starting with `\s+//`
		size_t index = 0;
		// Check for trailing comment
		while (index < src.length)
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				continue;
			}
			switch (src[index])
			{
			case '/':
				// Check for trailing comment
				if (index + 1 < src.length && src[index + 1] == '/')
				{
					JsonValue.LineComment lc;
					size_t parsedLen = parseLineCommentImpl(lc, src[index..$]);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d", index));
					dst.value = lc.value;
					index = index + parsedLen;
					return index;
				}
				else if (index + 1 < src.length && src[index + 1] == '*')
				{
					JsonValue.BlockComment bc;
					size_t dummyLine, dummyCol;
					size_t parsedLen = parseBlockCommentImpl(bc, src[index..$], dummyLine, dummyCol);
					enforce(parsedLen > 0,
						format("Failed to parse block comment at index %d", index));
					if (dummyLine > 0)
					{
						// Block comment contains new lines, not a trailing comment
						return 0;
					}
					dst.value = bc.value[0];
					index = index + parsedLen;
					return index;
				}
				else
				{
					return 0;
				}
			default:
				// end of value
				return 0;
			}
		}
		return 0;
	}
	private size_t parseObjectKeyValueImpl(ref JsonValue.JsonKey dstKey, ref JsonValue dstValue,
		in char[] src, size_t offset, ref size_t line, ref size_t col) @safe
	{
		// srcは必ずキーの先頭
		size_t index = 0;
		void trailingCommentCheck(ref JsonValue dstVal)
		{
			JsonValue.TrailingComment trailingComment;
			auto trailingCommentLen = parseTrailingCommentImpl(trailingComment, src[index..$]);
			if (trailingCommentLen > 0)
			{
				dstVal._comments ~= JsonValue.Comment(trailingComment);
				index += trailingCommentLen;
				col   += trailingCommentLen;
			}
		}
		void commentCheck(ref JsonValue dstVal)
		{
			if (index + 1 < src.length && src[index + 1] == '/')
			{
				JsonValue.LineComment lc;
				size_t parsedLen = parseLineCommentImpl(lc, src[index..$]);
				enforce(parsedLen > 0,
					format("Failed to parse line comment at index %d (line = %d, column = %d)", offset + index, line, col));
				dstValue._comments ~= JsonValue.Comment(lc);
				index += parsedLen;
				col   += parsedLen;
			}
			else if (index + 1 < src.length && src[index + 1] == '*')
			{
				JsonValue.BlockComment bc;
				size_t parsedLen = parseBlockCommentImpl(bc, src[index..$], line, col);
				enforce(parsedLen > 0,
					format("Failed to parse block comment at index %d (line = %d, column = %d)", offset + index, line, col));
				dstValue._comments ~= JsonValue.Comment(bc);
				index += parsedLen;
			}
			else
			{
				enforce(false,
					format("Unexpected '/' when parsing object key %d (line = %d, column = %d)", offset + index, line, col));
			}
		}
		// キー解析
		if (src[index] == '"')
		{
			JsonValue.JsonString tmpKey;
			size_t parsedLen = parseStringImpl(tmpKey, src[index..$], line, col);
			enforce(parsedLen > 0, "Failed to parse double-quoted key");
			dstKey = JsonValue.JsonKey(tmpKey.value, QuotedStyle.doubleQuoted);
			index += parsedLen;
		}
		else if (src[index] == '\'')
		{
			JsonValue.JsonString tmpKey;
			size_t parsedLen = parseStringSingleQuoteImpl(tmpKey, src[index..$], line, col);
			enforce(parsedLen > 0, "Failed to parse single-quoted key");
			dstKey = JsonValue.JsonKey(tmpKey.value, QuotedStyle.singleQuoted);
			index += parsedLen;
		}
		else
		{
			// Unquoted key (identifier)
			size_t start = index;
			while (index < src.length && (
				(src[index] >= 'a' && src[index] <= 'z') ||
				(src[index] >= 'A' && src[index] <= 'Z') ||
				(src[index] >= '0' && src[index] <= '9') ||
				src[index] == '_' || src[index] == '$'))
			{
				index++;
				col++;
			}
			enforce(index > start, "Invalid object key");
			enforce(!strict || src[start] < '0' || src[start] > '9', "Invalid object key: Starts with a digit");
			auto keyStr = allocStr();
			keyStr ~= src[start .. index];
			dstKey = JsonValue.JsonKey(keyStr, QuotedStyle.unquoted);
		}
		// コロンを探す
		while (index < src.length && src[index] != ':')
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				col   += wsLen;
				continue;
			}
			switch (src[index])
			{
			case '\n', '\r':
				if (src[index] == '\r' && index + 1 < src.length && src[index + 1] == '\n')
					index++;
				index++;
				line++;
				col = 1;
				break;
			case '/':
				commentCheck(dstValue);
				break;
			default:
				enforce(false, "Expected ':' after object key");
			}
		}
		enforce(index < src.length && src[index] == ':', "Expected ':' after object key");
		index++;
		col++;
		
		// 値解析
		while (index < src.length)
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				col   += wsLen;
				continue;
			}
			// 値の先頭からparseを呼ぶ
			switch (src[index])
			{
			case '{':
				size_t parsedLen = parseObjectImpl(dstValue, src[index..$], offset + index, line, col);
				enforce(parsedLen > 0,
					format("Failed to parse object at index %d (line = %d, column = %d)", offset + index, line, col));
				index += parsedLen;
				trailingCommentCheck(dstValue);
				return index;
			case '[':
				size_t parsedLen = parseArrayImpl(dstValue, src[index..$], offset + index, line, col);
				enforce(parsedLen > 0,
					format("Failed to parse array at index %d (line = %d, column = %d)", offset + index, line, col));
				index += parsedLen;
				trailingCommentCheck(dstValue);
				return index;
			case '"':
				JsonValue.JsonString tmpStr;
				size_t parsedLen = parseStringImpl(tmpStr, src[index..$], line, col);
				enforce(parsedLen > 0, "Failed to parse string at ");
				dstValue._assignInst(tmpStr);
				index += parsedLen;
				trailingCommentCheck(dstValue);
				return index;
			case '\'':
				JsonValue.JsonString tmpStr;
				size_t parsedLen = parseStringSingleQuoteImpl(tmpStr, src[index..$], line, col);
				dstValue._assignInst(tmpStr);
				index += parsedLen;
				trailingCommentCheck(dstValue);
				return index;
			case '/':
				commentCheck(dstValue);
				break;
			case '\n', '\r':
				if (src[index] == '\r' && index + 1 < src.length && src[index + 1] == '\n')
					index++;
				index++;
				line++;
				col = 1;
				break;
			case '-', '+', '.', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'I', 'N':
				size_t parsedLen = parseNumberImpl(dstValue, src[index..$]);
				enforce(parsedLen > 0,
					format("Failed to parse number at index %d (line = %d, column = %d)", offset + index, line, col));
				index += parsedLen;
				col   += parsedLen;
				trailingCommentCheck(dstValue);
				return index;
			case 'n':
				enforce(src[index..$].startsWith("null"), "Unexpected token for value");
				dstValue._assignInst(null);
				index += 4;
				col   += 4;
				trailingCommentCheck(dstValue);
				return index;
			case 't':
				enforce(src[index..$].startsWith("true"), "Unexpected token for value");
				dstValue._assignInst(true);
				index += 4;
				col   += 4;
				trailingCommentCheck(dstValue);
				return index;
			case 'f':
				enforce(src[index..$].startsWith("false"), "Unexpected token for value");
				dstValue._assignInst(false);
				index += 5;
				col   += 5;
				trailingCommentCheck(dstValue);
				return index;
			default:
				enforce(false, "Unexpected token for value");
			}
		}
		return index;
	}
	
	private size_t parseObjectImpl(ref JsonValue dst, in char[] src, size_t offset, ref size_t line, ref size_t col) @safe
	{
		// Parse JSON5 object starting with `{`
		assert(src.length >= 1 && src[0] == '{', "Invalid json object");
		size_t index = 1;
		col++;
		bool expectKey = true;
		bool expectComma = false;
		bool tailingComma = false;
		bool singleLineObject = true;
		
		// Create empty object
		auto obj = allocDic!(JsonValue.JsonKey, JsonValue);
		void trailingCommentCheck(ref JsonValue dstValue)
		{
			if (dstValue.hasTrailingComment)
				return;
			JsonValue.TrailingComment trailingComment;
			auto trailingCommentLen = parseTrailingCommentImpl(trailingComment, src[index..$]);
			if (trailingCommentLen > 0)
			{
				dstValue._comments ~= JsonValue.Comment(trailingComment);
				index += trailingCommentLen;
				col   += trailingCommentLen;
			}
		}
		JsonValue.JsonKey currKey = JsonValue.JsonKey.init;
		JsonValue currValue = undefinedValue();
		
		while (index < src.length)
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				col   += wsLen;
				continue;
			}
			switch (src[index])
			{
			case '}':
				index++;
				col++;
				if (currValue.type != JsonValue.Type.undefined)
					obj.append(currKey, currValue);
				dst._assignInst(JsonValue.JsonObject(obj, tailingComma, singleLineObject));
				trailingCommentCheck(dst);
				return index;
			case '\n', '\r':
				// skip newline
				index++;
				if (src[index - 1] == '\r' && index < src.length && src[index] == '\n')
					index++;
				line++;
				col = 1;
				singleLineObject = false;
				if (currValue.type != JsonValue.Type.undefined)
				{
					// Trailing comment has ended the value
					obj.append(currKey, currValue);
					currKey = JsonValue.JsonKey.init;
					currValue = undefinedValue();
				}
				break;
			case '/':
				// Check for line comment
				if (index + 1 < src.length && src[index + 1] == '/')
				{
					JsonValue.LineComment lc;
					size_t parsedLen = parseLineCommentImpl(lc, src[index..$]);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d (line = %d, column = %d)", offset + index, line, col));
					assert(dst.type == JsonValue.Type.undefined);
					currValue._comments ~= JsonValue.Comment(lc);
					index += parsedLen;
					col   += parsedLen;
				}
				else if (index + 1 < src.length && src[index + 1] == '*')
				{
					JsonValue.BlockComment bc;
					size_t parsedLen = parseBlockCommentImpl(bc, src[index..$], line, col);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d (line = %d, column = %d)", offset + index, line, col));
					currValue._comments ~= JsonValue.Comment(bc);
					index += parsedLen;
				}
				else
				{
					enforce(false, format("Unexpected '/' at index %d (line = %d, column = %d)", offset + index, line, col));
				}
				break;
			default:
				// Parse key-value pair
				if (expectKey)
				{
					size_t parsedLen = parseObjectKeyValueImpl(currKey, currValue, src[index..$], offset + index, line, col);
					enforce(parsedLen > 0,
						format("Failed to parse object key-value pair at index %d (line = %d, column = %d)", offset + index, line, col));
					index += parsedLen;
					expectKey = false;
					expectComma = true;
					tailingComma = false;
					trailingCommentCheck(currValue);
				}
				else if (expectComma)
				{
					if (src[index] == ',')
					{
						index++;
						col++;
						expectKey = true;
						expectComma = false;
						tailingComma = true;
						// 改行で確定した値は追加済み。以降のコメントは次の値に付ける
						if (currValue.type != JsonValue.Type.undefined)
						{
							trailingCommentCheck(currValue);
							obj.append(currKey, currValue);
							currKey = JsonValue.JsonKey.init;
							currValue = undefinedValue();
						}
					}
					else
					{
						enforce(false,
							format("Expected ',' at index %d (line = %d, column = %d)", offset + index, line, col));
					}
				}
				else
				{
					enforce(false,
						format("Unexpected token at index %d (line = %d, column = %d)", offset + index, line, col));
				}
			}
		}
		enforce(!strict,
			format("Unterminated object at index %d (line = %d, column = %d)", offset + index, line, col));
		return index;
	}
	
	private size_t parseArrayElementImpl(ref JsonValue dst, in char[] src, size_t offset, ref size_t line, ref size_t col)
	{
		// srcは必ず値の先頭
		size_t index = 0;
		void trailingCommentCheck(ref JsonValue dstVal)
		{
			JsonValue.TrailingComment trailingComment;
			auto trailingCommentLen = parseTrailingCommentImpl(trailingComment, src[index..$]);
			if (trailingCommentLen > 0)
			{
				dstVal._comments ~= JsonValue.Comment(trailingComment);
				index += trailingCommentLen;
				col   += trailingCommentLen;
			}
		}
		while (index < src.length)
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				col   += wsLen;
				continue;
			}
			switch (src[index])
			{
			case '{':
				size_t parsedLen = parseObjectImpl(dst, src[index..$], offset + index, line, col);
				enforce(parsedLen > 0,
					format("Failed to parse object at index %d (line = %d, column = %d)", offset + index, line, col));
				index += parsedLen;
				trailingCommentCheck(dst);
				return index;
			case '[':
				size_t parsedLen = parseArrayImpl(dst, src[index..$], offset + index, line, col);
				enforce(parsedLen > 0,
					format("Failed to parse array at index %d (line = %d, column = %d)", offset + index, line, col));
				index += parsedLen;
				trailingCommentCheck(dst);
				return index;
			case '"':
				JsonValue.JsonString tmpStr;
				size_t parsedLen = parseStringImpl(tmpStr, src[index..$], line, col);
				enforce(parsedLen > 0, "Failed to parse string at ");
				dst._assignInst(tmpStr);
				index += parsedLen;
				trailingCommentCheck(dst);
				return index;
			case '\'':
				JsonValue.JsonString tmpStr;
				size_t parsedLen = parseStringSingleQuoteImpl(tmpStr, src[index..$], line, col);
				enforce(parsedLen > 0, "Failed to parse single-quoted string");
				dst._assignInst(tmpStr);
				index += parsedLen;
				trailingCommentCheck(dst);
				return index;
			case '/':
				if (index + 1 < src.length && src[index + 1] == '/')
				{
					JsonValue.LineComment lc;
					size_t parsedLen = parseLineCommentImpl(lc, src[index..$]);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d (line = %d, column = %d)", offset + index, line, col));
					dst._comments ~= JsonValue.Comment(lc);
					index += parsedLen;
					col   += parsedLen;
				}
				else if (index + 1 < src.length && src[index + 1] == '*')
				{
					JsonValue.BlockComment bc;
					size_t parsedLen = parseBlockCommentImpl(bc, src[index..$], line, col);
					enforce(parsedLen > 0,
						format("Failed to parse block comment at index %d (line = %d, column = %d)", offset + index, line, col));
					dst._comments ~= JsonValue.Comment(bc);
					index += parsedLen;
				}
				else
				{
					enforce(false, format("Unexpected '/' at index %d (line = %d, column = %d)", offset + index, line, col));
				}
				break;
			case '\n', '\r':
				index++;
				if (src[index - 1] == '\r' && index < src.length && src[index] == '\n')
					index++;
				line++;
				col = 1;
				break;
			case '-', '+', '.', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'I', 'N':
				size_t parsedLen = parseNumberImpl(dst, src[index..$]);
				enforce(parsedLen > 0,
					format("Failed to parse number at index %d (line = %d, column = %d)", offset + index, line, col));
				index += parsedLen;
				col   += parsedLen;
				trailingCommentCheck(dst);
				return index;
			case 'n':
				enforce(src[index..$].startsWith("null"), "Unexpected token for value");
				dst._assignInst(null);
				index += 4;
				col   += 4;
				trailingCommentCheck(dst);
				return index;
			case 't':
				enforce(src[index..$].startsWith("true"), "Unexpected token for value");
				dst._assignInst(true);
				index += 4;
				col   += 4;
				trailingCommentCheck(dst);
				return index;
			case 'f':
				enforce(src[index..$].startsWith("false"), "Unexpected token for value");
				dst._assignInst(false);
				index += 5;
				col   += 5;
				trailingCommentCheck(dst);
				return index;
			default:
				enforce(false, "Unexpected token for value");
			}
		}
		return index;
	}
	
	private size_t parseArrayImpl(ref JsonValue dst, in char[] src, size_t offset, ref size_t line, ref size_t col) @safe
	{
		// Parse JSON5 object starting with `[`
		assert(src.length >= 1 && src[0] == '[', "Invalid json object");
		
		size_t index = 1;
		col++;
		bool expectValue = true;
		bool expectComma = false;
		bool tailingComma = false;
		bool singleLineObject = true;
		
		// Create empty object
		auto ary = allocAry!(JsonValue);
		void trailingCommentCheck(ref JsonValue dstValue)
		{
			JsonValue.TrailingComment trailingComment;
			auto trailingCommentLen = parseTrailingCommentImpl(trailingComment, src[index..$]);
			if (trailingCommentLen > 0)
			{
				dstValue._comments ~= JsonValue.Comment(trailingComment);
				index += trailingCommentLen;
				col   += trailingCommentLen;
			}
		}
		
		JsonValue currValue = undefinedValue();
		
		while (index < src.length)
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				col   += wsLen;
				continue;
			}
			switch (src[index])
			{
			case ']':
				index++;
				col++;
				if (currValue.type != JsonValue.Type.undefined)
					ary ~= currValue;
				dst._assignInst(JsonValue.JsonArray(ary, tailingComma, singleLineObject));
				trailingCommentCheck(dst);
				return index;
			case '\n', '\r':
				index++;
				if (src[index - 1] == '\r' && index < src.length && src[index] == '\n')
					index++;
				line++;
				singleLineObject = false;
				col = 1;
				if (currValue.type != JsonValue.Type.undefined)
				{
					ary ~= currValue;
					currValue = undefinedValue();
				}
				break;
			case '/':
				// Check for line comment
				if (index + 1 < src.length && src[index + 1] == '/')
				{
					JsonValue.LineComment lc;
					size_t parsedLen = parseLineCommentImpl(lc, src[index..$]);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d (line = %d, column = %d)", offset + index, line, col));
					currValue._comments ~= JsonValue.Comment(lc);
					index += parsedLen;
					col   += parsedLen;
				}
				else if (index + 1 < src.length && src[index + 1] == '*')
				{
					JsonValue.BlockComment bc;
					size_t parsedLen = parseBlockCommentImpl(bc, src[index..$], line, col);
					enforce(parsedLen > 0,
						format("Failed to parse block comment at index %d (line = %d, column = %d)", offset + index, line, col));
					currValue._comments ~= JsonValue.Comment(bc);
					index += parsedLen;
				}
				else
				{
					enforce(false, format("Unexpected '/' at index %d (line = %d, column = %d)", offset + index, line, col));
				}
				break;
			default:
				if (expectValue)
				{
					// Parse value
					size_t parsedLen = parseArrayElementImpl(currValue, src[index..$], offset + index, line, col);
					enforce(parsedLen > 0,
						format("Failed to parse array element at index %d (line = %d, column = %d)", offset + index, line, col));
					index += parsedLen;
					expectValue = false;
					expectComma = true;
					tailingComma = false;
					trailingCommentCheck(currValue);
				}
				else if (expectComma)
				{
					if (src[index] == ',')
					{
						index++;
						col++;
						expectValue = true;
						expectComma = false;
						tailingComma = true;
						// 改行で確定した値は追加済み。以降のコメントは次の値に付ける
						if (currValue.type != JsonValue.Type.undefined)
						{
							trailingCommentCheck(currValue);
							ary ~= currValue;
							currValue = undefinedValue();
						}
					}
					else
					{
						enforce(false, format("Expected ',' at index %d (line = %d, column = %d)", offset + index, line, col));
					}
				}
				else
				{
					enforce(false, format("Unexpected token at index %d (line = %d, column = %d)", offset + index, line, col));
				}
				break;
			}
		}
		
		enforce(!strict,
			format("Unterminated array at index %d (line = %d, column = %d)", offset + index, line, col));
		return index;
	}
	
	/***************************************************************************
	 * JSON5のテキストを解析する
	 * 
	 * 既定では、不正な入力でも読める範囲をなるべく読む。不正な入力をエラーにする場合は `strict` を指定する。
	 * Params:
	 *      src = JSON5のテキスト
	 * Returns:
	 *      解析した値。`strict` が `false` で値を読み取れない場合は、未定義値を返すことがある。
	 * Throws:
	 *      読み進められない入力の場合は `Exception` を投げる。
	 */
	JsonValue parse(in char[] src) @safe
	{
		JsonValue ret = undefinedValue;
		size_t index = 0;
		size_t line  = 1;
		size_t col   = 1;
		
		void trailingCommentCheck()
		{
			JsonValue.TrailingComment trailingComment;
			auto trailingCommentLen = parseTrailingCommentImpl(trailingComment, src[index..$]);
			if (trailingCommentLen > 0)
			{
				ret._comments ~= JsonValue.Comment(trailingComment);
				index += trailingCommentLen;
				col   += trailingCommentLen;
			}
		}
		
		while (index < src.length)
		{
			if (const wsLen = whitespaceLength(src[index .. $]))
			{
				index += wsLen;
				col   += wsLen;
				continue;
			}
			enforce(!strict || ret.type == JsonValue.Type.undefined
				|| src[index].among('\n', '\r', '/'),
				format("Unexpected token after value at index %d (line = %d, column = %d)", index, line, col));
			switch (src[index])
			{
			case '{':
				size_t parsedLen = parseObjectImpl(ret, src[index..$], index, line, col);
				enforce(parsedLen > 0, format("Failed to parse object at index %s", index));
				index += parsedLen;
				trailingCommentCheck();
				continue;
			case '[':
				size_t parsedLen = parseArrayImpl(ret, src[index..$], index, line, col);
				enforce(parsedLen > 0, format("Failed to parse array at index %s", index));
				index += parsedLen;
				trailingCommentCheck();
				continue;
			case '"':
				JsonValue.JsonString tmpStr;
				size_t parsedLen = parseStringImpl(tmpStr, src[index..$], line, col);
				enforce(parsedLen > 0,
					format("Failed to parse string at index %d (line = %d, column = %d)", index, line, col));
				ret._assignInst(tmpStr);
				index += parsedLen;
				trailingCommentCheck();
				continue;
			case '\'':
				JsonValue.JsonString tmpStr;
				size_t parsedLen = parseStringSingleQuoteImpl(tmpStr, src[index..$], line, col);
				enforce(parsedLen > 0, format("Failed to parse single quote string at index %s", index));
				ret._assignInst(tmpStr);
				index += parsedLen;
				trailingCommentCheck();
				continue;
			case '/':
				// Check for line comment
				if (index + 1 < src.length && src[index + 1] == '/')
				{
					JsonValue.LineComment lc;
					size_t parsedLen = parseLineCommentImpl(lc, src[index..$]);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d (line = %d, column = %d)", index, line, col));
					ret._comments ~= ret.type == JsonValue.Type.undefined
						? JsonValue.Comment(lc)
						: JsonValue.Comment(JsonValue.TrailingComment(lc.value));
					index += parsedLen;
					col   += parsedLen;
				}
				else if (index + 1 < src.length && src[index + 1] == '*')
				{
					JsonValue.BlockComment bc;
					size_t parsedLen = parseBlockCommentImpl(bc, src[index..$], line, col);
					enforce(parsedLen > 0,
						format("Failed to parse line comment at index %d (line = %d, column = %d)", index, line, col));
					ret._comments ~= JsonValue.Comment(bc);
					index += parsedLen;
				}
				else
				{
					enforce(false, format("Unexpected '/' at index %d (line = %d, column = %d)", index, line, col));
				}
				continue;
			case '\n', '\r':
				if (src[index] == '\r' && index + 1 < src.length && src[index + 1] == '\n')
				{
					line++;
					col = 1;
					index += 2;
				}
				else
				{
					line++;
					col = 1;
					index++;
				}
				continue;
			case '-', '+', '.', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9', 'I', 'N':
				size_t parsedLen = parseNumberImpl(ret, src[index..$]);
				enforce(parsedLen > 0,
					format("Failed to parse numeric value at index %d (line=%d, column=%d)", index, line, col));
				index += parsedLen;
				col   += parsedLen;
				trailingCommentCheck();
				continue;
			case 'n':
				enforce(src[index..$].startsWith("null"),
					format("Unexpected token at index %d (line=%d, column=%d)", index, line, col));
				ret = make(null);
				index += 4;
				col   += 4;
				trailingCommentCheck();
				continue;
			case 't':
				enforce(src[index..$].startsWith("true"),
					format("Unexpected token at index %d (line=%d, column=%d)", index, line, col));
				ret = make(true);
				index += 4;
				col   += 4;
				trailingCommentCheck();
				continue;
			case 'f':
				enforce(src[index..$].startsWith("false"),
					format("Unexpected token at index %d (line=%d, column=%d)", index, line, col));
				ret = make(false);
				index += 5;
				col   += 5;
				trailingCommentCheck();
				continue;
			default:
				// Handle other JSON value types: numbers, booleans, null
				// This part needs more robust parsing logic for different value types.
				// For now, we'll just advance the index if it's not a recognized start character.
				// A full parser would need to look ahead to identify numbers, booleans, null, etc.
				enforce(!strict, format("Unexpected token at index %d (line = %d, column = %d)", index, line, col));
				index++;
				col++;
			}
		}
		enforce(!strict || ret.type != JsonValue.Type.undefined,
			format("No value found at index %d (line = %d, column = %d)", index, line, col));
		return ret;
	}
	
	/// strictな解析
	@safe unittest
	{
		import std.math: isClose;
		Json5Builder builder;
		// 既定では、読める範囲をなるべく読む
		assert(builder.parse("1.2.3").get!double.isClose(1.2));
		
		// strictを指定すると、不正な入力で例外を投げる
		builder.strict = true;
		assert(builder.parse("{a: 1.2, /* comment */ b: [1, 2,],}").getValue!double("a").isClose(1.2));
		assertThrown(builder.parse("1.2.3"));
	}
	
	//##########################################################################
	//##### MARK: - - Stringify
	//##########################################################################
	
	/***************************************************************************
	 * Options for pretty-printing JSON
	 */
	enum JsonPrettyPrintOptions: uint
	{
		none = 0,
		escapeNonAscii = 1 << 0,
		escapeSlash    = 1 << 1,
	}
	private void _putPrettyStringJsonCommentImpl(OutputRange)(ref OutputRange dst,
		ref const(Array!(JsonValue.Comment)) comments,
		in char[] indent, in char[] newline, size_t indentLevel,
		JsonPrettyPrintOptions options, bool forceBlock = false) const
	{
		foreach (ref comment; comments)
		{
			comment.match!(
				(ref const(JsonValue.LineComment) lineComment) {
					if (forceBlock)
					{
						put(dst, indent.repeat(indentLevel));
						put(dst, "/*");
						put(dst, cast(string)lineComment.value[]);
						put(dst, "*/");
						put(dst, newline);
					}
					else
					{
						put(dst, indent.repeat(indentLevel));
						put(dst, "//");
						put(dst, cast(string)lineComment.value[]);
						put(dst, newline);
					}
				},
				(ref const(JsonValue.BlockComment) blockComment) {
					put(dst, indent.repeat(indentLevel));
					if (blockComment.value.length == 0)
					{
						put(dst, "/**/");
						put(dst, newline);
						return;
					}
					else if (blockComment.value.length == 1)
					{
						put(dst, "/*");
						put(dst, cast(string)blockComment.value[0]);
						put(dst, "*/");
						put(dst, newline);
						return;
					}
					else
					{
						put(dst, "/*");
						foreach (c; blockComment.value[])
						{
							put(dst, cast(string)c[]);
							put(dst, newline);
						}
						put(dst, "*/");
					}
				},
				(ref const _) {}
			);
		}
	}
	
	private void _putPrettyStringJsonTrailingCommentImpl(OutputRange)(ref OutputRange dst,
		ref const(Array!(JsonValue.Comment)) comments, bool blockType) const
	{
		if (comments.length == 0)
			return;
		comments[$ - 1].match!(
			(ref const(JsonValue.TrailingComment) trailingComment) {
				if (blockType)
				{
					put(dst, " /*");
					put(dst, cast(string)trailingComment.value[]);
					put(dst, "*/");
				}
				else
				{
					put(dst, " //");
					put(dst, cast(string)trailingComment.value[]);
				}
			},
			(_) {}
		);
	}
	
	private void _putPrettyStringJsonStringImpl(OutputRange)(ref OutputRange dst, in char[] value, bool singleQuoted,
		JsonPrettyPrintOptions options) const
	{
		import std.ascii: isASCII, isDigit;
		import std.utf: byWchar, stride;
		
		char quote = singleQuoted ? '\'' : '"';
		put(dst, quote);
		size_t index = 0;
		while (index < value.length)
		{
			char c = value[index];
			bool escape = false;
			// Escape control characters and quotes
			switch (c)
			{
			case '"', '\'':
				if (c == quote)
				{
					put(dst, '\\');
					put(dst, c);
					escape = true;
				}
				break;
			case '\\':
				put(dst, "\\\\");
				escape = true;
				break;
			case '/':
				if (options & JsonPrettyPrintOptions.escapeSlash)
				{
					put(dst, "\\/");
					escape = true;
				}
				break;
			case '\b': put(dst, "\\b"); escape = true; break;
			case '\f': put(dst, "\\f"); escape = true; break;
			case '\n': put(dst, "\\n"); escape = true; break;
			case '\r': put(dst, "\\r"); escape = true; break;
			case '\t': put(dst, "\\t"); escape = true; break;
			case '\v': put(dst, "\\v"); escape = true; break;
			case '\0':
				// JSON5では、8進数のエスケープと紛らわしいため、`\0` の直後に数字を置けない
				put(dst, index + 1 < value.length && isDigit(value[index + 1]) ? "\\u0000" : "\\0");
				escape = true;
				break;
			default:
				if (options & JsonPrettyPrintOptions.escapeNonAscii && !isASCII(c))
				{
					// Convert to wchar and escape non-ASCII
					import std.utf : byWchar;
					auto cnt = stride(value, index);
					put(dst, format("\\u%04X", value[index .. index + cnt].byWchar.front));
					index += cnt - 1; // -1 because index++ at the end
				}
				break;
			}
			if (!escape)
				put(dst, c);
			index++;
		}
		put(dst, quote);
	}
	
	// 引用符を付けずに出力できるキーかどうかを判定する。
	// 数字で始まるキーは、寛容な解析で読んだ書式を保つために許容する
	private static bool isUnquotableKey(in char[] key) @safe pure
	{
		import std.ascii: isASCII, isDigit;
		import std.uni: isAlpha;
		import std.utf: byDchar;
		if (key.length == 0)
			return false;
		foreach (c; key.byDchar)
		{
			if (!c.isAlpha && c != '_' && c != '$' && !(c.isASCII && c.isDigit))
				return false;
		}
		return true;
	}
	
	private void _putPrettyStringJsonKeyImpl(OutputRange)(ref OutputRange dst, ref const(JsonValue.JsonKey) key) const
	{
		const keyStr = cast(const(char)[])key.value[];
		if (key.quotedStyle == QuotedStyle.unquoted && isUnquotableKey(keyStr))
		{
			put(dst, keyStr);
		}
		else
		{
			// 文字列の値に対するオプションは、キーには適用しない
			_putPrettyStringJsonStringImpl(dst, keyStr, key.quotedStyle == QuotedStyle.singleQuoted,
				JsonPrettyPrintOptions.none);
		}
	}
	
	private void _putPrettyStringJsonUIntegerImpl(OutputRange)(ref OutputRange dst,
		ref const(JsonValue.JsonUInteger) intVal) const
	{
		if (intVal.hex)
		{
			auto val = intVal.value;
			if (intVal.positiveSign)
				put(dst, "+");
			if (val <= 0xFF)
			{
				formattedWrite(dst, "0x%02X", val);
			}
			else if (val <= 0xFFFF)
			{
				formattedWrite(dst, "0x%04X", val);
			}
			else if (val <= 0xFFFFFFFFUL)
			{
				formattedWrite(dst, "0x%08X", val);
			}
			else
			{
				formattedWrite(dst, "0x%016X", val);
			}
		}
		else
		{
			if (intVal.positiveSign)
			{
				formattedWrite(dst, "%+d", intVal.value);
			}
			else
			{
				formattedWrite(dst, "%d", intVal.value);
			}
		}
	}
	private void _putPrettyStringJsonIntegerImpl(OutputRange)(ref OutputRange dst,
		ref const(JsonValue.JsonInteger) intVal) const
	{
		if (intVal.hex)
		{
			long val = intVal.value;
			if (val < 0)
			{
				put(dst, "-");
				val = -val;
			}
			else
			{
				if (intVal.positiveSign)
					put(dst, "+");
			}
			if (val <= 0xFF)
			{
				formattedWrite(dst, "0x%02X", val);
			}
			else if (val <= 0xFFFF)
			{
				formattedWrite(dst, "0x%04X", val);
			}
			else if (val <= 0xFFFFFFFFUL)
			{
				formattedWrite(dst, "0x%08X", val);
			}
			else
			{
				formattedWrite(dst, "0x%016X", val);
			}
		}
		else
		{
			if (intVal.positiveSign)
			{
				formattedWrite(dst, "%+d", intVal.value);
			}
			else
			{
				formattedWrite(dst, "%d", intVal.value);
			}
		}
	}
	
	private void _putPrettyStringJsonFloatingPointImpl(OutputRange)(ref OutputRange dst,
		ref const(JsonValue.JsonFloatingPoint) fpVal) const
	{
		import std.math: isNaN, isInfinity;
		
		// formatの出力する nan や inf はJSON5として無効なため、書式指定によらずリテラルを出力する
		if (isNaN(fpVal.value))
		{
			// NaNの負号は数値として意味を持たず、演算結果に付くこともあるため出力しない
			put(dst, fpVal.positiveSign ? "+NaN" : "NaN");
			return;
		}
		if (isInfinity(fpVal.value))
		{
			if (fpVal.value < 0)
			{
				put(dst, "-Infinity");
			}
			else
			{
				put(dst, fpVal.positiveSign ? "+Infinity" : "Infinity");
			}
			return;
		}
		
		char[64] buf;
		if (fpVal.withExponent)
		{
			if (fpVal.precision == 0)
			{
				auto valStrs = sformat(buf[], fpVal.positiveSign ? "%+e" : "%e", fpVal.value).split("e");
				// eの後ろは +02 など符号と2桁以上の数字となるため必ず3以上
				assert(valStrs.length == 2 && valStrs[1].length > 2);
				formattedWrite(dst, "%se%c%s",
					valStrs[0].stripRight("0"),         // 仮数部: 末尾の0をトリミングする
					valStrs[1][0],                      // 符号
					valStrs[1][1..$].stripLeft("0"));   // 指数部: 先頭の0をトリミングする
			}
			else
			{
				auto fmt = sformat(buf[], fpVal.positiveSign ? "%%+%de" : "%%%de", fpVal.precision);
				auto valStrs = sformat(buf[], fpVal.positiveSign ? "%+e" : "%e", fpVal.value).split("e");
				assert(valStrs.length == 2 && valStrs[1].length > 2);
				formattedWrite(dst, "%se%c%s",
					valStrs[0],                         // 仮数部: 末尾の0はトリミングしない
					valStrs[1][0],                      // 符号
					valStrs[1][1..$].stripLeft("0"));   // 指数部: 先頭の0をトリミングする
			}
		}
		else
		{
			if (fpVal.precision == 0)
			{
				auto valStr = sformat(buf[], fpVal.positiveSign ? "%+f" : "%f", fpVal.value).stripRight("0");
				if (fpVal.leadingDecimalPoint && valStr.startsWith("0."))
					put(dst, valStr[1 .. $]);
				else
					put(dst, valStr);
				if (fpVal.tailingDecimalPoint && !valStr.canFind('.'))
					put(dst, ".");
				if (!fpVal.tailingDecimalPoint && valStr[$-1] == '.')
					put(dst, "0");
			}
			else
			{
				auto fmt = fpVal.positiveSign ? sformat(buf[], "%%+.%df", fpVal.precision)
					: sformat(buf[], "%%.%df", fpVal.precision);
				auto valStr = sformat(buf[], fmt, fpVal.value);
				if (fpVal.leadingDecimalPoint && valStr.startsWith("0."))
					put(dst, valStr[1 .. $]);
				else
					put(dst, valStr);
				if (fpVal.tailingDecimalPoint && !valStr.canFind('.'))
					put(dst, ".");
			}
		}
	}
	
	private void _putPrettyStringJsonObjectImpl(OutputRange)(ref OutputRange dst, ref const(JsonValue.JsonObject) obj,
		in char[] indent, in char[] newline, size_t indentLevel,
		JsonPrettyPrintOptions options) const
	{
		if (obj.value.empty)
		{
			put(dst, "{}");
			return;
		}
		put(dst, "{");
		if (obj.singleLine)
		{
			foreach (i, ref kv; obj.value.byKeyValue)
			{
				_putPrettyStringJsonCommentImpl(dst, kv.value._comments, " ", null, 1, options, true);
				if (kv.value.type == JsonType.undefined)
					continue;
				put(dst, " ");
				
				// Output key
				_putPrettyStringJsonKeyImpl(dst, kv.key);
				// Value
				put(dst, ": ");
				_putPrettyStringImpl(dst, kv.value, indent, newline, indentLevel, options);
				_putPrettyStringJsonTrailingCommentImpl(dst, kv.value._comments, true);
				if (i + 1 < obj.value.length || obj.tailingComma)
					put(dst, ",");
				if (i + 1 == obj.value.length)
					put(dst, " ");
			}
		}
		else
		{
			put(dst, newline);
			foreach (i, ref kv; obj.value.byKeyValue)
			{
				_putPrettyStringJsonCommentImpl(dst, kv.value._comments,
					indent, newline, indentLevel + 1, options, false);
				if (kv.value.type == JsonType.undefined)
					continue;
				put(dst, indent.repeat(indentLevel + 1));
				
				// Output key
				_putPrettyStringJsonKeyImpl(dst, kv.key);
				// Value
				put(dst, ": ");
				_putPrettyStringImpl(dst, kv.value, indent, newline, indentLevel + 1, options);
				if (i + 1 < obj.value.length || obj.tailingComma)
					put(dst, ",");
				_putPrettyStringJsonTrailingCommentImpl(dst, kv.value._comments, false);
				put(dst, newline);
			}
			put(dst, indent.repeat(indentLevel));
		}
		put(dst, "}");
	}
	
	private void _putPrettyStringJsonArrayImpl(OutputRange)(ref OutputRange dst, ref const(JsonValue.JsonArray) ary,
		in char[] indent, in char[] newline, size_t indentLevel,
		JsonPrettyPrintOptions options) const
	{
		if (ary.value.length == 0)
		{
			put(dst, "[]");
			return;
		}
		put(dst, "[");
		if (ary.singleLine)
		{
			foreach (i, ref v; ary.value)
			{
				put(dst, " ");
				_putPrettyStringImpl(dst, v, indent, newline, indentLevel, options);
				_putPrettyStringJsonTrailingCommentImpl(dst, v._comments, true);
				if (i + 1 != ary.value.length || ary.tailingComma)
					put(dst, ",");
				if (i + 1 == ary.value.length)
					put(dst, " ");
			}
		}
		else
		{
			put(dst, newline);
			foreach (i, ref v; ary.value)
			{
				put(dst, indent.repeat(indentLevel + 1));
				_putPrettyStringJsonCommentImpl(dst, v._comments, indent, newline, indentLevel + 1, options);
				_putPrettyStringImpl(dst, v, indent, newline, indentLevel + 1, options);
				_putPrettyStringJsonTrailingCommentImpl(dst, v._comments, false);
				if (i + 1 != ary.value.length || ary.tailingComma)
					put(dst, ",");
				put(dst, newline);
			}
			put(dst, indent.repeat(indentLevel));
		}
		put(dst, "]");
	}
	
	private void _putPrettyStringImpl(OutputRange)(ref OutputRange dst, ref const(JsonValue) value,
		in char[] indent, in char[] newline, size_t indentLevel,
		JsonPrettyPrintOptions options) const @safe
	{
		final switch (value.type)
		{
		case JsonType.undefined:
			// ignore
			break;
		case JsonType.string:
			_putPrettyStringJsonStringImpl(dst, cast(const(char)[])value.asString.value[],
				value.asString.singleQuoted, options);
			break;
		case JsonType.integer:
			_putPrettyStringJsonIntegerImpl(dst, value.asInteger);
			break;
		case JsonType.uinteger:
			_putPrettyStringJsonUIntegerImpl(dst, value.asUInteger);
			break;
		case JsonType.floating:
			_putPrettyStringJsonFloatingPointImpl(dst, value.asFloatingPoint);
			break;
		case JsonType.boolean:
			put(dst, value.get!bool ? "true" : "false");
			break;
		case JsonType.nullfied:
			put(dst, "null");
			break;
		case JsonType.array:
			_putPrettyStringJsonArrayImpl(dst, value.asArray, indent, newline, indentLevel, options);
			break;
		case JsonType.object:
			_putPrettyStringJsonObjectImpl(dst, value.asObject, indent, newline, indentLevel, options);
			break;
		}
	}
	
	/***************************************************************************
	 * Convert JSON value to pretty-printed string
	 */
	void toPrettyString(OutputRange)(ref OutputRange dst, JsonValue value,
		in char[] indent = "\t", in char[] newline = "\n",
		JsonPrettyPrintOptions options = JsonPrettyPrintOptions.none) @safe
	{
		_putPrettyStringJsonCommentImpl(dst, value._comments, indent, newline, 0, options);
		_putPrettyStringImpl(dst, value, indent, newline, 0, options);
		_putPrettyStringJsonTrailingCommentImpl(dst, value._comments, false);
	}
	
	//##########################################################################
	//##### MARK: - - Update
	//##########################################################################
	
	private void _updateValue(T)(ref JsonValue dst, auto ref T src) @safe
	{
		alias US = Unqual!T;
		static if (is(US == JsonValue))
		{
			src._instance.match!(
				(ref JsonString s) => _updateValue(dst, s.value),
				(ref JsonInteger s) => _updateValue(dst, s.value),
				(ref JsonUInteger s) => _updateValue(dst, s.value),
				(ref JsonFloatingPoint s) => _updateValue(dst, s.value),
				(ref bool s) => _updateValue(dst, s),
				(ref JsonArray s) => _updateValue(dst, s),
				(ref JsonObject s) => _updateValue(dst, s),
				(ref typeof(null) s) => _updateValue(dst, s),
				(ref JsonValue.UndefinedValue s) @trusted { dst._instance = JsonValue.UndefinedValue.init; },
			);
		}
		else static if (is(US == String) || isSomeString!US)
		{
			dst._instance.match!(
				(ref JsonString v) { v.value = cast(String)src[]; },
				(_) @trusted { dst._instance = JsonString(cast(String)src[]); });
		}
		else static if (isIntegral!US && isSigned!US)
		{
			dst._instance.match!(
				(ref JsonInteger v) { v.value = src; },
				(_) @trusted { dst._instance = JsonInteger(cast(long)src); });
		}
		else static if (isIntegral!US && isUnsigned!US)
		{
			dst._instance.match!(
				(ref JsonUInteger v) { v.value = src; },
				(_) @trusted { dst._instance = JsonUInteger(cast(ulong)src); });
		}
		else static if (isFloatingPoint!US)
		{
			dst._instance.match!(
				(ref JsonFloatingPoint v) { v.value = src; },
				(_) @trusted { dst._instance = JsonFloatingPoint(cast(double)src); });
		}
		else static if (isBoolean!US)
		{
			() @trusted { dst._instance = src; }();
		}
		else static if (is(US == typeof(null)))
		{
			() @trusted { dst._instance = null; }();
		}
		else static if (is(US == JsonValue.UndefinedValue))
		{
			() @trusted { dst._instance = JsonValue.UndefinedValue.init; }();
		}
		else static if (isArray!US || is(US == Array!JsonValue))
		{
			dst._instance.match!(
				(ref JsonArray a) {
					a.value.length = src.length;
					foreach (i, ref e; src[])
						_updateValue(a.value[i], e);
				},
				(_) @trusted {
					auto tmp = allocAry!JsonValue;
					foreach (i, ref e; src[])
						tmp ~= serialize(e);
					dst._instance = JsonArray(tmp);
				});
		}
		else static if (isAssociativeArray!US || is(US == Dictionary!(JsonKey, JsonValue)))
		{
			dst._instance.match!(
				(ref JsonObject d) {
					// Merge: update/add keys from src, preserve original keys not in src
					// (order: original keys first, then newly added keys).
					auto tmp = allocDic!(JsonKey, JsonValue);
					foreach (ref orig; d.value.byKeyValue)
					{
						bool replaced = false;
						foreach (ref itm; src.byKeyValue)
						{
							static if (is(typeof(itm.key) == JsonKey))
								auto skey = itm.key;
							else
								auto skey = JsonKey(allocStr(itm.key));
							if (orig.key == skey)
							{
								_updateValue(orig.value, itm.value);
								tmp.append(orig.key, orig.value);
								replaced = true;
								break;
							}
						}
						if (!replaced)
							tmp.append(orig.key, orig.value);
					}
					foreach (ref itm; src.byKeyValue)
					{
						static if (is(typeof(itm.key) == JsonKey))
							auto skey = itm.key;
						else
							auto skey = JsonKey(allocStr(itm.key));
						if (!d.value.opIn(skey))
							tmp.append(skey, serialize(itm.value));
					}
					d.value = tmp;
				},
				(_) @trusted {
					auto tmp = allocDic!(JsonKey, JsonValue);
					foreach (ref itm; src.byKeyValue)
					{
						static if (is(typeof(itm.key) == JsonKey))
							tmp.append(itm.key, serialize(itm.value));
						else
							tmp.append(JsonKey(allocStr(itm.key)), serialize(itm.value));
					}
					dst._instance = JsonObject(tmp);
				});
		}
		else static if (is(US == JsonObject))
			_updateValue(dst, src.value);
		else static if (is(US == JsonArray))
			_updateValue(dst, src.value);
		else
		{
			dst._instance.match!(
				(ref US d) { d.value = src.value; },
				(_) @trusted { dst._instance = src; });
		}
	}
	
	/***************************************************************************
	 * Updates a JsonValue with struct data, preserving formatting as much as possible.
	 * 
	 * この関数はsrcの構造体データの値を使用して、dstのJsonValueの値部分のみを更新する目的で使用されます。
	 * dstは必ずオブジェクトである必要があります。さもなくば、emptyObjectで上書きされます。
	 * キーが存在しない場合は作成されます。
	 * 値の型が異なる場合は再作成されます。
	 */
	void update(T)(ref JsonValue dst, in T src) @safe
	{
		import std.base64;
		alias U = Unqual!T;
		static if (is(T == class) || is(T == interface))
		{
			if (src is null)
			{
				_updateValue(dst, null);
				return;
			}
		}
		static if (is(U == JsonValue))
			_updateValue(dst, src);
		else static if (is(U == StdJsonValue))
			_updateValue(dst, JsonValue(src, this));
		else static if (isSomeString!T)
			_updateValue(dst, src);
		else static if (isIntegral!T)
			_updateValue(dst, src);
		else static if (isFloatingPoint!T)
			_updateValue(dst, src);
		else static if (isBoolean!T)
			_updateValue(dst, src);
		else static if (isBinary!T)
			_updateValue(dst, Base64URLNoPadding.encode(src));
		else static if (is(T == typeof(null)))
			_updateValue(dst, src);
		else static if (isArray!T)
			_updateValue(dst, src);
		else static if (isAssociativeArray!T)
			_updateValue(dst, src);
		else static if (isTuple!T)
		{
			auto ary = allocAry!JsonValue();
			static foreach (idx; 0..src[].length)
				ary ~= serialize(src[idx]);
			_updateValue(dst, ary);
		}
		else static if (isSumType!T)
		{
			// SumTypeの場合
			// AggregateTypeの場合は、@kind属性で指定された値を付与して判別に用いる
			// それ以外の場合は、整数、実数、文字列、バイナリ、真偽値のいずれかがユニークでなければならない
			_updateValue(dst, src.match!(
				(ref e)
				{
					static if (isAggregateType!(typeof(e)) && hasKind!(typeof(e)))
					{
						auto obj = serialize(e);
						enum kind = getKind!(typeof(e));
						if (obj.type == JsonType.object)
							obj._reqObj.prepend(JsonKey(allocStr(kind.key)), make(kind.value));
						return obj;
					}
					else
					{
						return serialize(e);
					}
				}
			));
		}
		else static if (isPointer!T && isSerializable!T)
		{
			if (src is null)
				_updateValue(dst, null);
			else
				update(dst, *src);
		}
		else static if (isAggregateType!T && hasConvertJsonMethodA!T)
			_updateValue(dst, src.toJson(this));
		else static if (isAggregateType!T && hasConvertJsonMethodB!T)
			_updateValue(dst, deepCopy(src.toJson()));
		else static if (isAggregateType!T && hasConvertJsonMethodC!T)
			_updateValue(dst, JsonValue(src.toJson(), this));
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodA!T)
			_updateValue(dst, Base64URLNoPadding.encode(src.toBinary()));
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodB!T)
			_updateValue(dst, Base64URLNoPadding.encode(src.toRepresentation()));
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodC!T)
			_updateValue(dst, src.toRepresentation());
		else static if (isAggregateType!T)
		{
			auto obj = allocDic!(JsonKey, JsonValue)();
			static foreach (i, e; src.tupleof[])
			{
				// メンバー変数をシリアライズ
				// @ignore属性が付与されている場合はシリアライズしない
				// @ignoreIf属性が付与されている場合はその条件に合致する場合はシリアライズしない
				// @name属性が付与されている場合はその名前を使用する
				// @value属性が付与されている場合はその値を使用する
				// @converter属性が付与されている場合はその関数による変換値を使用する
				static if (isAccessible!e && !hasIgnore!e)
				{{
					alias appendObj = ()
					{
						static if (hasName!e)
							alias getname = () => JsonKey(allocStr(getName!e));
						else
							alias getname = () => JsonKey(allocStr(e.stringof));
						static if (hasConvBy!e && canConvTo!(e, string))
							alias getval = () => make(convTo!(e, string)(src.tupleof[i]));
						else static if (hasConvBy!e && canConvTo!(e, immutable(ubyte)[]))
							alias getval = () => serialize(convTo!(e, immutable(ubyte)[])(src.tupleof[i]));
						else static if (hasConvBy!e && canConvTo!(e, JsonValue))
						{
							alias getval = () {
								auto v = undefinedValue;
								convertTo!e(src.tupleof[i], v);
								return v;
							};
						}
						else static if (hasConvBy!e && canConvTo!(e, StdJsonValue))
						{
							alias getval = () {
								auto v = StdJsonValue.init;
								convertTo!e(src.tupleof[i], v);
								return make(v);
							};
						}
						else static if (hasValue!e)
							alias getval = () => serialize(getValue!e);
						else
							alias getval = () => serialize(src.tupleof[i]);
						obj.append(getname(), getval());
					};
					static if (hasIgnoreIf!e)
					{
						if (!getPredIgnoreIf!e(src.tupleof[i]))
							appendObj();
					}
					else
					{
						appendObj();
					}
				}}
			}
			_updateValue(dst, obj);
		}
		else
		{
			static assert(0, "Unsupported type for update: " ~ T.stringof);
		}
	}
	
	//##########################################################################
	//##### MARK: - - Serializer
	//##########################################################################
	
	/***************************************************************************
	 * Serialize a various data to JsonValue
	 * 
	 * The serialize function generates a JsonValue instance from the given data.
	 * The data type must be one of the following.
	 * 
	 * - JsonValue
	 * - Integral type (int, uint, long, ulong, short, ushort, byte, ubyte)
	 * - Floating point type (float, double)
	 * - bool
	 * - string
	 * - binary (immutable(ubyte)[])
	 * - null
	 * - Array
	 *   - Recursively serialized
	 * - AssociativeArray
	 *   - Key allows string only
	 *   - Recursively serialized
	 * - Tuple
	 *   - Converted to a array type JsonValue
	 *   - Recursively serialized
	 * - SumType
	 *   - Converted to a object type JsonValue
	 *     - All types have the @kind attribute
	 *   - Recursively serialized
	 * - Pointer
	 *   - The value it points to is serialized. A pointer to `void` or a function is not supported
	 * - Aggregate type (struct, class, union): meets one of the following conditions
	 *   - Composed of simple public member variables
	 *     - Converted to a object type JsonValue
	 *     - Recursively serialized
	 *     - If the @ignore attribute is present, do not serialize
	 *     - If the @ignoreIf attribute is present, do not serialize if the condition is met
	 *     - If the @name attribute is present, use that name
	 *     - If the @converter attribute is present, use that conversion proxy
	 *     - If output formatting attributes are present, they will be used to decorate the output.
	 *       - The @stringFormat attribute modifies string output.
	 *       - The @integralFormat attribute modifies integral output.
	 *       - The @floatingPointFormat attribute modifies floating-point output.
	 *       - The @arrayFormat attribute modifies array output.
	 *       - The @objectFormat attribute modifies object output.
	 *       - The @quotedKeyStyle attribute modifies object key output.
	 *   - toJson/fromJson methods, where fromJson is a static method
	 *   - toString/fromString methods, where fromString is a static method
	 * 
	 * A null reference to a class or an interface, and a null pointer, are serialized as `null`
	 * without calling methods such as `toJson`. Circular references are not detected.
	 */
	JsonValue serialize(T)(in T src) @safe
	{
		import std.base64;
		alias U = Unqual!T;
		static if (is(T == class) || is(T == interface))
		{
			// 参照がnullの場合は、メンバーも変換メソッドも使用できない
			if (src is null)
				return make(null);
		}
		static if (is(U == JsonValue))
			return deepCopy(src);
		else static if (is(U == StdJsonValue))
			return make(src);
		else static if (isSomeString!T)
			return make(src);
		else static if (isIntegral!T)
			return make(src);
		else static if (isFloatingPoint!T)
			return make(src);
		else static if (isBoolean!T)
			return make(src);
		else static if (isBinary!T)
			return make(Base64URLNoPadding.encode(src));
		else static if (is(T == typeof(null)))
			return make(src);
		else static if (isArray!T)
		{
			auto ary = allocAry!JsonValue();
			foreach (idx; 0..src.length)
				ary ~= serialize(src[idx]);
			return make(JsonArray(ary));
		}
		else static if (isAssociativeArray!T)
		{
			auto dic = allocDic!(JsonKey, JsonValue)();
			foreach (ref k, ref v; src)
				dic.append(JsonKey(allocStr(k)), serialize(v));
			return make(JsonObject(dic));
		}
		else static if (isTuple!T)
		{
			auto ary = allocAry!JsonValue();
			static foreach (idx; 0..src[].length)
				ary ~= serialize(src[idx]);
			return make(ary);
		}
		else static if (isSumType!T)
		{
			// SumTypeの場合
			// AggregateTypeの場合は、@kind属性で指定された値を付与して判別に用いる
			// それ以外の場合は、整数、実数、文字列、バイナリ、真偽値のいずれかがユニークでなければならない
			return src.match!(
				(ref e) @trusted
				{
					static if (isAggregateType!(typeof(e)) && hasKind!(typeof(e)))
					{
						alias Obj = Dictionary!(JsonKey, JsonValue);
						auto obj = serialize(e);
						enum kind = getKind!(typeof(e));
						if (obj.type == JsonType.object)
							obj._reqObj.prepend(JsonKey(allocStr(kind.key)), make(kind.value));
						return obj;
					}
					else
					{
						return serialize(e);
					}
				}
			);
		}
		else static if (isPointer!T && isSerializable!T)
			return src is null ? make(null) : serialize(*src);
		else static if (isAggregateType!T && hasConvertJsonMethodA!T)
			return src.toJson(this);
		else static if (isAggregateType!T && hasConvertJsonMethodB!T)
			return make(src.toJson());
		else static if (isAggregateType!T && hasConvertJsonMethodC!T)
			return make(src.toJson());
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodA!T)
			return make(Base64URLNoPadding.encode(src.toBinary()));
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodB!T)
			return make(Base64URLNoPadding.encode(src.toRepresentation()));
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodC!T)
			return make(src.toRepresentation());
		else static if (isAggregateType!T)
		{
			auto obj = allocDic!(JsonKey, JsonValue)();
			static foreach (i, e; src.tupleof[])
			{
				// メンバー変数をシリアライズ
				// @ignore属性が付与されている場合はシリアライズしない
				// @ignoreIf属性が付与されている場合はその条件に合致する場合はシリアライズしない
				// @name属性が付与されている場合はその名前を使用する
				// @value属性が付与されている場合はその値を使用する
				// @converter属性が付与されている場合はその関数による変換値を使用する
				static if (isAccessible!e && !hasIgnore!e)
				{{
					alias E = typeof(e);
					alias appendObj = ()
					{
						static if (hasName!e)
							alias getname = () => JsonKey(allocStr(getName!e));
						else
							alias getname = () => JsonKey(allocStr(e.stringof));
						static if (hasConvBy!e && canConvTo!(e, string))
							alias getval = () => make(convTo!(e, string)(src.tupleof[i]));
						else static if (hasConvBy!e && canConvTo!(e, immutable(ubyte)[]))
							alias getval = () => serialize(convTo!(e, immutable(ubyte)[])(src.tupleof[i]));
						else static if (hasConvBy!e && canConvTo!(e, JsonValue))
						{
							alias getval = () {
								auto v = undefinedValue;
								convertTo!e(src.tupleof[i], v);
								return v;
							};
						}
						else static if (hasConvBy!e && canConvTo!(e, StdJsonValue))
						{
							alias getval = () {
								auto v = StdJsonValue.init;
								convertTo!e(src.tupleof[i], v);
								return make(v);
							};
						}
						else static if (hasValue!e)
							alias getval = () => serialize(getValue!e);
						else
							alias getval = () => serialize(src.tupleof[i]);
						auto key = getname();
						auto val = getval();
						// コメント
						static foreach (c; getAttrJson5Comments!e)
							val.addComment(c.value, c.type);
						// キー
						static if (hasAttrJson5KeyQuotedStyle!e)
							key.quotedStyle = getAttrJson5KeyQuotedStyle!e.style;
						else static if (hasAttrJson5KeyQuotedStyle!T)
							key.quotedStyle = getAttrJson5KeyQuotedStyle!T.style;
						// 各型の修飾
						static if (isSomeString!E && hasAttrJson5StringFormat!e)
						{
							assert(val.type == JsonType.string);
							val.asString.singleQuoted = getAttrJson5StringFormat!e.singleQuoted;
						}
						else static if (isIntegral!E && isSigned!E && hasAttrJson5IntegralFormat!e)
						{
							assert(val.type == JsonType.integer);
							val.asInteger.positiveSign = getAttrJson5IntegralFormat!e.positiveSign;
							val.asInteger.hex          = getAttrJson5IntegralFormat!e.hex;
						}
						else static if (isIntegral!E && isUnsigned!E && hasAttrJson5IntegralFormat!e)
						{
							assert(val.type == JsonType.uinteger);
							val.asUInteger.positiveSign = getAttrJson5IntegralFormat!e.positiveSign;
							val.asUInteger.hex          = getAttrJson5IntegralFormat!e.hex;
						}
						else static if (isFloatingPoint!E && hasAttrJson5FloatingPointFormat!e)
						{
							assert(val.type == JsonType.floating);
							val.asFloatingPoint.leadingDecimalPoint = getAttrJson5FloatingPointFormat!e.leadingDecimalPoint;
							val.asFloatingPoint.tailingDecimalPoint = getAttrJson5FloatingPointFormat!e.tailingDecimalPoint;
							val.asFloatingPoint.positiveSign        = getAttrJson5FloatingPointFormat!e.positiveSign;
							val.asFloatingPoint.withExponent        = getAttrJson5FloatingPointFormat!e.withExponent;
							val.asFloatingPoint.precision           = getAttrJson5FloatingPointFormat!e.precision;
						}
						else static if (isArray!E && hasAttrJson5ArrayFormat!e)
						{
							assert(val.type == JsonType.array);
							val.asArray.tailingComma = getAttrJson5ArrayFormat!e.tailingComma;
							val.asArray.singleLine   = getAttrJson5ArrayFormat!e.singleLine;
						}
						else static if (isAggregateType!E && hasAttrJson5ObjectFormat!e)
						{
							// 参照がnullの場合はオブジェクトにならない
							if (val.type == JsonType.object)
							{
								val.asObject.tailingComma = getAttrJson5ObjectFormat!e.tailingComma;
								val.asObject.singleLine   = getAttrJson5ObjectFormat!e.singleLine;
							}
						}
						else
						{
							// 何もしない
						}
						// 配列の要素に対する修飾
						static if (isArray!E && isSomeString!(ElementType!E) && hasAttrJson5StringFormat!e)
						{
							foreach (ref elm; val._reqArray[])
							{
								assert(elm.type == JsonType.string);
								elm.asString.singleQuoted = getAttrJson5StringFormat!e.singleQuoted;
							}
						}
						else static if (isArray!E && isIntegral!(ElementType!E) && isSigned!(ElementType!E)
							&& hasAttrJson5IntegralFormat!e)
						{
							foreach (ref elm; val._reqArray[])
							{
								assert(elm.type == JsonType.integer);
								elm.asInteger.positiveSign = getAttrJson5IntegralFormat!e.positiveSign;
								elm.asInteger.hex          = getAttrJson5IntegralFormat!e.hex;
							}
						}
						else static if (isArray!E && isIntegral!(ElementType!E) && isUnsigned!(ElementType!E)
							&& hasAttrJson5IntegralFormat!e)
						{
							foreach (ref elm; val._reqArray[])
							{
								assert(elm.type == JsonType.uinteger);
								elm.asUInteger.positiveSign = getAttrJson5IntegralFormat!e.positiveSign;
								elm.asUInteger.hex          = getAttrJson5IntegralFormat!e.hex;
							}
						}
						else static if (isArray!E && isFloatingPoint!(ElementType!E)
							&& hasAttrJson5FloatingPointFormat!e)
						{
							enum fpFormat = getAttrJson5FloatingPointFormat!e;
							foreach (ref elm; val._reqArray[])
							{
								assert(elm.type == JsonType.floating);
								elm.asFloatingPoint.leadingDecimalPoint = fpFormat.leadingDecimalPoint;
								elm.asFloatingPoint.tailingDecimalPoint = fpFormat.tailingDecimalPoint;
								elm.asFloatingPoint.positiveSign        = fpFormat.positiveSign;
								elm.asFloatingPoint.withExponent        = fpFormat.withExponent;
								elm.asFloatingPoint.precision           = fpFormat.precision;
							}
						}
						else static if (isArray!E && isAggregateType!(ElementType!E) && hasAttrJson5ObjectFormat!e)
						{
							foreach (ref elm; val._reqArray[])
							{
								// 参照がnullの場合はオブジェクトにならない
								if (elm.type == JsonType.object)
								{
									elm.asObject.tailingComma = getAttrJson5ObjectFormat!e.tailingComma;
									elm.asObject.singleLine   = getAttrJson5ObjectFormat!e.singleLine;
								}
							}
						}
						else
						{
							// 何もしない
							// 多重配列は今のところ非対応
						}
						obj.append(key, val);
					};
					static if (hasIgnoreIf!(e, const(E)))
					{
						if (!getPredIgnoreIf!e(src.tupleof[i]))
							appendObj();
					}
					else static if (hasIgnoreIf!(e, T))
					{
						if (!getPredIgnoreIf!e(src))
							appendObj();
					}
					else static if (isPointer!(typeof(e)) && e.stringof == "this")
					{
						// Workaround of closure
						if (false)
							appendObj();
					}
					else
					{
						appendObj();
					}
				}}
			}
			static if (hasAttrJson5ObjectFormat!T)
			{
				return make(JsonObject(obj,
					getAttrJson5ObjectFormat!T.tailingComma,
					getAttrJson5ObjectFormat!T.singleLine));
			}
			else
			{
				return make(JsonObject(obj));
			}
		}
		else
		{
			return undefinedValue();
		}
	}
	
	
	//##########################################################################
	//##### MARK: - - Deserializer
	//##########################################################################
	
	/***************************************************************************
	 * Deserialize JSON value to specified structure
	 * 
	 * The deserialize function generates value from JsonValue instance.
	 * The data type must be one of the following.
	 * 
	 * - JsonValue
	 * - Integral type (int, uint, long, ulong, short, ushort, byte, ubyte)
	 * - Floating point type (float, double)
	 * - bool
	 * - string
	 * - binary (immutable(ubyte)[])
	 * - null
	 * - Array
	 *   - Recursively deserialized
	 * - AssociativeArray
	 *   - Recursively deserialized
	 * - SumType
	 *   - Converted from a map type JsonValue
	 *     - All types have the @kind attribute
	 *   - Recursively deserialized
	 * - Pointer
	 *   - Deserialized into the value it points to. See below for a null pointer
	 * - Aggregate type (struct, class, union): meets one of the following conditions
	 *   - Composed of simple public member variables
	 *     - Converted to a map type JsonValue
	 *     - Recursively deserialized
	 *     - If the @ignore attribute is present, do not deserialize
	 *     - If the @ignoreIf attribute is present, do not deserialize if the condition is met
	 *     - If the @name attribute is present, use that name
	 *     - If the @converter attribute is present, use that conversion proxy
	 *     - If the @essential attribute is present, throw an exception if deserialization fails
	 *   - toJson/fromJson methods, where fromJson is a static method
	 *   - toBinary/fromBinary methods, where fromBinary is a static method
	 *   - toRepresentation/fromRepresentation methods, where fromRepresentation is a static method
	 * 
	 * If the kind of the value does not match the destination type, it depends on `strict`.
	 * 
	 * - `false` (default): The value is ignored without an exception. An array becomes empty, and
	 *   a scalar becomes the default value of its type. Associative arrays, aggregate types,
	 *   and missing elements of a Tuple are left unchanged.
	 * - `true`: An exception is thrown. The overload that returns `bool` returns `false` instead.
	 * 
	 * An enum based on an integral type is converted from an integer, or from a string that exactly
	 * matches the name of a member. An unknown name is treated as a mismatch.
	 * 
	 * A malformed Base64URL string for binary data also depends on `strict`. By default, the binary
	 * becomes empty, and a type with `fromBinary` or `fromRepresentation` is left unchanged.
	 * 
	 * `null` and `undefined` are treated as having no value, which is not a mismatch except for a Tuple.
	 * An instance of a class or the target of a pointer is not created automatically. If the
	 * destination is null, it is left null, or an exception is thrown when `strict` is `true`.
	 * Create the instance beforehand, use a converter such as `@convBy`, or define `fromJson`.
	 * If the source is `null`, an existing instance is left unchanged.
	 */
	void deserializeImpl(T)(in JsonValue src, ref T dst) @safe
	{
		import voile.misc: decodeBase64URL;
		alias U = Unqual!T;
		static if (is(U == JsonValue))
			dst = deepCopy(src);
		else static if (is(U == StdJsonValue))
			dst = src.toStdJson();
		else static if (isSomeString!T)
		{
			src._hasContents(strict, JsonType.string);
			dst = src.get!U;
		}
		else static if (is(U == enum) && isIntegral!U)
		{
			if (src._hasContents(strict,
				JsonType.integer, JsonType.uinteger, JsonType.floating, JsonType.string)
			 && src.type == JsonType.string)
			{
				dst = U.init;
				try
					dst = src.get!string.to!U;
				catch (ConvException e)
				{
					if (strict)
						throw e;
				}
			}
			else
			{
				dst = src.get!U;
			}
		}
		else static if (isIntegral!T)
		{
			src._hasContents(strict, JsonType.integer, JsonType.uinteger, JsonType.floating);
			dst = src.get!U;
		}
		else static if (isFloatingPoint!T)
		{
			src._hasContents(strict, JsonType.integer, JsonType.uinteger, JsonType.floating);
			dst = src.get!U;
		}
		else static if (isBoolean!T)
		{
			src._hasContents(strict,
				JsonType.boolean, JsonType.integer, JsonType.uinteger, JsonType.string);
			dst = src.get!U;
		}
		else static if (isBinary!T)
		{
			src._hasContents(strict, JsonType.string);
			immutable(ubyte)[] bin;
			decodeBase64URL(src.get!string, bin, strict);
			dst = bin;
		}
		else static if (is(T == typeof(null)))
			dst = null;
		else static if (isArray!T)
		{
			// 配列
			if (src._hasContents(strict, JsonType.array))
			{
				dst.length = src._reqArray.length;
				foreach (i, ref e; src._reqArray)
					deserializeImpl(e, dst[i]);
			}
			else
			{
				dst.length = 0;
			}
		}
		else static if (isAssociativeArray!T)
		{
			// 連想配列
			if (src._hasContents(strict, JsonType.object)) foreach (ref e; src._reqObj.byKeyValue)
			{
				ValueType!T value;
				deserializeImpl(e.value, value);
				dst[e.key.value[]] = value;
			}
		}
		else static if (isTuple!T)
		{
			immutable hasElements = src._hasContents(strict, JsonType.array);
			immutable elementCount = hasElements ? src._reqArray.length : 0;
			enforce(!strict || elementCount >= dst.length,
				format("Cannot deserialize: An array of %d or more elements is required", dst.length));
			static foreach (idx; 0..dst.length)
			{
				if (idx < elementCount)
					deserializeImpl(src._reqArray[idx], dst[idx]);
			}
		}
		else static if (isSumType!T)
		{
			// SumTypeの場合
			// AggregateTypeの場合は、@kind属性で指定された値を付与して判別に用いる
			// それ以外の場合は、整数、実数、文字列、バイナリ、真偽値のいずれかがユニークでなければならない
			bool found = false;
			switch (src.type)
			{
			case JsonType.integer:
			case JsonType.uinteger:
				alias Types = Filter!(isIntegral, T.Types);
				static if (Types.length == 1)
				{
					Types[0] ret;
					deserializeImpl(src, ret);
					(() @trusted => dst = ret.move)();
					found = true;
				}
				break;
			case JsonType.floating:
				alias Types = Filter!(isFloatingPoint, T.Types);
				static if (Types.length == 1)
				{
					Types[0] ret;
					deserializeImpl(src, ret);
					(() @trusted => dst = ret.move)();
					found = true;
				}
				break;
			case JsonType.string:
				alias Types1 = Filter!(isSomeString, T.Types);
				alias Types2 = Filter!(isBinary, T.Types);
				static if (Types1.length == 1 && Types2.length == 0)
				{
					Types1[0] ret;
					deserializeImpl(src, ret);
					(() @trusted => dst = ret.move)();
					found = true;
				}
				else static if (Types1.length == 0 && Types2.length == 1)
				{
					Types2[0] ret;
					deserializeImpl(src, ret);
					(() @trusted => dst = ret.move)();
					found = true;
				}
				else
				{
					// Ignore
				}
				break;
			case JsonType.nullfied:
				import std.typecons: Nullable, NullableRef;
				enum isNullable(X) = is(X == typeof(null)) || isInstanceOf!(Nullable, X) || isInstanceOf!(NullableRef, X);
				alias Types = Filter!(isNullable, T.Types);
				static if (Types.length == 1)
				{
					static if (is(Types[0] == typeof(null)))
						dst = null;
					else
						dst.nullify();
				}
				break;
			case JsonType.undefined:
				// Ignore
				break;
			case JsonType.boolean:
				alias Types = Filter!(isBoolean, T.Types);
				static if (Types.length == 1)
				{
					Types[0] ret;
					deserializeImpl(src, ret);
					(() @trusted => dst = ret.move)();
					found = true;
				}
				break;
			case JsonType.array:
				alias Types = Filter!(isArrayWithoutBinary, T.Types);
				static if (Types.length == 1)
				{
					Types[0] ret;
					deserializeImpl(src, ret);
					(() @trusted => dst = ret.move)();
					found = true;
				}
				break;
			case JsonType.object:
				immutable kinds = [staticMap!(getKind, Filter!(isAggregateType, T.Types))];
				size_t kindIdx = -1;
				static if (kinds.length)
				{
					// 復元する型を選ぶため、オブジェクト内のキーの位置ではなく、kinds(=Types)の番号を記録する
					foreach (ref e; src._reqObj.byKeyValue)
					{
						foreach (i, kind; kinds)
						{
							if (e.key.value[] == kind.key
							 && e.value.type == JsonType.string
							 && e.value._reqStr[] == kind.value)
							{
								kindIdx = i;
								break;
							}
						}
						if (kindIdx != -1)
							break;
					}
				}
				if (kindIdx != -1)
				{
					// isAggregateType
					alias Types = Filter!(isAggregateType, T.Types);
					static foreach (i, E; Types)
					{
						if (kindIdx == i)
						{
							E ret;
							deserializeImpl(src, ret);
							(() @trusted => dst = ret.move)();
							found = true;
						}
					}
				}
				else
				{
					// isAssociativeArray
					alias Types = Filter!(isAssociativeArray, T.Types);
					static if (Types.length == 1)
					{
						Types[0] ret;
						deserializeImpl(src, ret);
						(() @trusted => dst = ret.move)();
						found = true;
					}
				}
				break;
			default:
				// Ignore
				break;
			}
			enforce(!strict || found
			 || src.type == JsonType.nullfied || src.type == JsonType.undefined,
				format("Cannot deserialize: No type of the SumType matches the value of %s", src.type));
		}
		else static if (isPointer!T && isSerializable!T && isMutable!(PointerTarget!T))
		{
			// nullは値がないことを表すため、参照先を変更しない
			if (src.type == JsonType.nullfied || src.type == JsonType.undefined)
				return;
			if (dst is null)
			{
				enforce(!strict, "Cannot deserialize: The destination pointer is null");
				return;
			}
			deserializeImpl(src, *dst);
		}
		else static if (isAggregateType!T && hasConvertJsonMethodA!T)
			dst = T.fromJson(src);
		else static if (isAggregateType!T && hasConvertJsonMethodB!T)
			dst = T.fromJson(src);
		else static if (isAggregateType!T && hasConvertJsonMethodC!T)
			dst = T.fromJson(src.toStdJson());
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodA!T)
		{
			immutable(ubyte)[] bin;
			if (decodeBase64URL(src.get!string, bin, strict))
				dst = T.fromBinary(bin);
		}
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodB!T)
		{
			immutable(ubyte)[] bin;
			if (decodeBase64URL(src.get!string, bin, strict))
				dst = T.fromRepresentation(bin);
		}
		else static if (isAggregateType!T && hasConvertJsonBinaryMethodC!T)
			dst = T.fromRepresentation(src.get!string);
		else static if (isAggregateType!T)
		{
			// その他の構造体・クラス
			static if (is(T == class) || is(T == interface))
			{
				// インスタンスの確保はアロケーターの役割だが、未対応のため生成しない
				if (dst is null)
				{
					enforce(!src._hasContents(strict, JsonType.object) || !strict,
						"Cannot deserialize: The destination class reference is null");
					return;
				}
			}
			static foreach (i, m; dst.tupleof[])
			{{
				// メンバー変数をデシリアライズ
				// @ignore属性が付与されている場合はデシリアライズしない
				// @ignoreIf属性が付与されている場合はその条件に合致する場合はシリアライズしない
				// @name属性が付与されている場合はその名前を使用する
				// @converter属性が付与されている場合はその関数による変換値を使用する
				// @essential属性が付与されている場合は変換できない場合に例外を投げる
				static if (hasEssential!m)
					bool found = false;
				static if (isAccessible!m && !hasIgnore!m)
				{
					static if (hasIgnoreIf!(m, const(JsonValue)))
						bool isIgnored = getPredIgnoreIf!m(src);
					else static if (hasIgnoreIf!(m, typeof(m), const(JsonValue)))
						bool isIgnored = getPredIgnoreIf!(m, typeof(m), const(JsonValue))(dst.tupleof[i], src);
					else static if (hasIgnoreIf!(m, const(T), const(JsonValue)))
						bool isIgnored = getPredIgnoreIf!(m, const(T), const(JsonValue))(dst, src);
					else
						enum isIgnored = false;
					if (!isIgnored && src._hasContents(strict, JsonType.object)) foreach (ref e; src._reqObj.byKeyValue)
					{
						static if (hasName!m)
							enum memberName = getName!m;
						else
							enum memberName = m.stringof;
						
						if (e.key.value == memberName)
						{
							static if (hasConvBy!m && canConvFrom!(m, string))
								dst.tupleof[i] = (() @trusted => convFrom!(m, string)(e.value.get!string))();
							else static if (hasConvBy!m && canConvFrom!(m, immutable(ubyte)[]))
							{
								immutable(ubyte)[] tmp;
								deserializeImpl(e.value, tmp);
								dst.tupleof[i] = (() @trusted => convFrom!(m, immutable(ubyte)[])(tmp))();
							}
							else static if (hasConvBy!m && canConvFrom!(m, JsonValue))
								dst.tupleof[i] = convFrom!(m, JsonValue)(e.value);
							else static if (hasConvBy!m && canConvFrom!(m, StdJsonValue))
								dst.tupleof[i] = convFrom!(m, StdJsonValue)(e.value.toStdJson());
							else
								deserializeImpl(e.value, dst.tupleof[i]);
							static if (hasEssential!m)
								found = true;
							break;
						}
					}
				}
				static if (hasEssential!m)
					enforce(found, "Essential member[" ~ m.stringof ~ "] is not found.");
			}}
		}
		else
		{
			// ignore
		}
	}
	/// ditto
	bool deserialize(T)(in JsonValue src, ref T dst) @safe
	{
		return !deserializeImpl(src, dst).collectException;
	}
	/// ditto
	T deserialize(T)(in JsonValue src) @safe
	{
		T dst;
		deserializeImpl(src, dst);
		return dst;
	}
}

//######################################################################
//##### MARK: - Export Types
//######################################################################

alias Json5Builder       = Json5BuilderImpl!Json5DefaultAllocator;
///
alias Json5Value         = Json5Builder.JsonValue;
///
alias Json5Type          = Json5Builder.JsonType;
///
alias Json5String        = Json5Builder.JsonValue.JsonString;
///
alias Json5UInteger      = Json5Builder.JsonValue.JsonUInteger;
///
alias Json5Integer       = Json5Builder.JsonValue.JsonInteger;
///
alias Json5FloatingPoint = Json5Builder.JsonValue.JsonFloatingPoint;
///
alias Json5Object        = Json5Builder.JsonValue.JsonObject;
///
alias Json5Array         = Json5Builder.JsonValue.JsonArray;
///
alias Json5Options       = Json5Builder.JsonPrettyPrintOptions;

private __gshared Json5Builder g_defaultBuilder;

// 初期化後に変更しないため、複数のスレッドから同時に参照しても競合しない
private ref Json5Builder defaultBuilder() @trusted nothrow @nogc
{
	return g_defaultBuilder;
}

///
Json5Value makeJson(T)(in T val) @safe
{
	return defaultBuilder.make(val);
}
///
Json5Value parseJson(in char[] str) @safe
{
	return defaultBuilder.parse(str);
}
///
Json5Value serializeToJson(T)(in T src) @safe
{
	return defaultBuilder.serialize(src);
}
///
string serializeToJsonString(T)(in T src, in char[] indent = "\t", in char[] newline = "\n",
		Json5Options options = Json5Options.none) @safe
{
	auto app = appender!string;
	defaultBuilder.toPrettyString(app, defaultBuilder.serialize(src), indent, newline, options);
	return app.data;
}
///
bool deserializeFromJson(T)(in Json5Value src, ref T dst) @safe
{
	return defaultBuilder.deserialize(src, dst);
}
/// ditto
T deserializeFromJson(T)(in Json5Value src) @safe
{
	return defaultBuilder.deserialize!T(src);
}
/// ditto
bool deserializeFromJsonString(T)(in char[] src, ref T dst) @safe
{
	return deserializeFromJson(defaultBuilder.parse(src), dst);
}
/// ditto
T deserializeFromJsonString(T)(in char[] src) @safe
{
	return deserializeFromJson!T(defaultBuilder.parse(src));
}
///
@safe unittest
{
	struct Data
	{
		int x;
		int y;
	}
	auto dat1 = Data(1, 2);
	auto str1 = dat1.serializeToJsonString();
	assert(str1 == `
	{
		"x": 1,
		"y": 2
	}`.outdent.chompPrefix("\n"));
	auto jv1 = parseJson(str1);
	assert(jv1.getValue!int("x") == 1);
	assert(jv1.getValue!int("y") == 2);
	
	auto dat2 = deserializeFromJsonString!Data(`{ x: 1, y: 2 }`);
	assert(dat1 == dat2);
	
	auto jv2 = dat1.serializeToJson();
	assert(jv2.getValue!int("x") == 1);
	assert(jv2.getValue!int("y") == 2);
	
	auto dat3 = deserializeFromJson!Data(makeJson(["x": 1, "y": 2]));
	assert(dat3 == dat1);
	
	// 2-argument overload of deserializeFromJsonString
	Data dat4;
	bool ok = deserializeFromJsonString(`{ x: 1, y: 2 }`, dat4);
	assert(ok);
	assert(dat4 == dat1);
}

//######################################################################
//##### MARK: - Unittests
//######################################################################
///
@system unittest
{
	import std.math: isClose;
	Json5Builder builder;
	// 文字列
	auto jv = builder.make("test");
	assert(jv.get!string == "test");
	assert(jv.get!uint == 0);
	assert(jv.get!bool);
	assert(jv.get!(typeof(null)) is null);
	assert(jv.get!(string[string]) is null);
	// 符号あり数値
	jv = builder.make(10);
	assert(jv.get!int == 10);
	assert(jv.get!uint == 10);
	assert(jv.get!float.isClose(10));
	assert(jv.get!string == "");
	assert(jv.get!bool);
	assert(jv.get!(typeof(null)) is null);
	assert(jv.get!(string[string]) is null);
	// 符号なし整数
	jv = builder.make(11U);
	assert(jv.get!int == 11);
	assert(jv.get!uint == 11);
	assert(jv.get!float.isClose(11));
	assert(jv.get!string == "");
	assert(jv.get!bool);
	assert(jv.get!(typeof(null)) is null);
	assert(jv.get!(string[string]) is null);
	// 浮動小数点数
	jv = builder.make(12.3);
	assert(jv.get!float.isClose(12.3));
	assert(jv.get!int == 12);
	assert(jv.get!uint == 12);
	assert(jv.get!string == "");
	assert(jv.get!(typeof(null)) is null);
	assert(jv.get!(string[string]) is null);
	// 論理値
	jv = builder.make(true);
	assert(jv.get!bool);
	jv = builder.make(false);
	assert(!jv.get!bool);
	// NULL
	jv = builder.make(null);
	assert(jv.get!(typeof(null)) is null);
	// 配列
	jv = builder.make(["test1", "test2"]);
	assert(jv.get!(string[]).length == 2);
	assert(jv.get!(string[]) == ["test1", "test2"]);
	// 連想配列
	jv = builder.make(["test": "value"]);
	assert(jv.get!(string[string])["test"] == "value");
	jv = builder.make(["test2": 42]);
	assert(jv.get!(int[string])["test2"] == 42);
	jv = builder.make(["test3": builder.make(true)]);
	assert(jv.get!(bool[string])["test3"] == true);
	
	jv = builder.make(cast(const string)"test");
	assert(jv.get!string == "test");
	
	jv = builder.make(cast(const ubyte[])"\x01\x02\x03");
	assert(jv.get!(ubyte[]) == [1, 2, 3]);
}

@system unittest
{
	import std.math: isClose;
	Json5Builder builder;
	Json5Value jv;
	
	// 数値
	jv = builder.parse("0x123F");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!uint == 0x123F);
	jv = builder.parse("0x8FFFFFFFFFFF123F");
	assert(jv.type == Json5Type.uinteger);
	assert(jv.get!ulong == 0x8FFFFFFFFFFF123FUL);
	
	jv = builder.parse("456");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 456);
	assert(!jv.asInteger.positiveSign);
	
	jv = builder.parse("+456");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 456);
	assert(jv.asInteger.positiveSign);
	
	jv = builder.parse("0.25");
	assert(jv.type == Json5Type.floating);
	assert(jv.get!double == 0.25);
	
	jv = builder.parse("0.25e-3");
	assert(jv.type == Json5Type.floating);
	assert(jv.get!double == 0.00025);
	
	jv = builder.parse("5e3");
	assert(jv.type == Json5Type.floating);
	assert(jv.get!double == 5000.0);
	
	// 文字列
	jv = builder.parse(`"aaaaa"`);
	assert(jv.type == Json5Type.string);
	assert(jv.get!string == "aaaaa");
	
	jv = builder.parse(`"aa\n\'a\"a\t\v\f\b\r\/\\a\u2000a\0a"`);
	assert(jv.type == Json5Type.string);
	assert(jv.get!string == "aa\n\'a\"a\t\v\f\b\r/\\a\u2000a\0a");
	
	jv = builder.parse("\"aa\naa\\\rabbb\\\r\nccc\\\nddd\rxeee\r\nfff\\k\"");
	assert(jv.type == Json5Type.string);
	assert(jv.get!string == "aa\naaabbbcccddd\nxeee\nfffk");
	
	jv = builder.parse(`'aaaaa'`);
	assert(jv.type == Json5Type.string);
	assert(jv.get!string == "aaaaa");
	
	jv = builder.parse(`'aa\n\'a\"a\t\v\f\b\r\/\\a\u2000a\0a'`);
	assert(jv.type == Json5Type.string);
	assert(jv.get!string == "aa\n\'a\"a\t\v\f\b\r/\\a\u2000a\0a");
	
	jv = builder.parse("\'aa\naa\\\rabbb\\\r\nccc\\\nddd\rxeee\r\nfff\\k\'");
	assert(jv.type == Json5Type.string);
	assert(jv.get!string == "aa\naaabbbcccddd\nxeee\nfffk");
	assert(!jv.hasTrailingComment);
	
	// ラインコメントのみ
	jv = builder.parse("// this is a line comment\n123");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 123);
	assert(jv.getCommentLength() == 1);
	assert(jv.isLineComment(0));
	assert(!jv.isTrailingComment(0));
	assert(!jv.isBlockComment(0));
	assert(jv.asLineComment(0).value[] == " this is a line comment");
	assert(jv.getComment(0) == "this is a line comment");
	
	// ブロックコメントのみ
	jv = builder.parse("/* block comment */456");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 456);
	assert(jv.getCommentLength() == 1);
	assert(!jv.isLineComment(0));
	assert(jv.isBlockComment(0));
	assert(jv.asBlockComment(0).value[0] == " block comment ");
	assert(jv.getComment(0) == "block comment");

	// 複数行ブロックコメント
	jv = builder.parse("/* line1\nline2\nline3 */789");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 789);
	assert(jv.getCommentLength() == 1);
	assert(!jv.isLineComment(0));
	assert(jv.isBlockComment(0));
	assert(jv.asBlockComment(0)[0] == " line1");
	assert(jv.asBlockComment(0)[1] == "line2");
	assert(jv.asBlockComment(0)[2] == "line3 ");
	assert(jv.getComment(0) == " line1\nline2\nline3");

	// ラインコメントとブロックコメントの混在
	jv = builder.parse("// comment1\n/* comment2 */100");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 100);
	assert(jv.getCommentLength() == 2);
	assert(jv.isLineComment(0));
	assert(!jv.isBlockComment(0));
	assert(!jv.isLineComment(1));
	assert(jv.isBlockComment(1));
	assert(jv.asLineComment(0).value[] == " comment1");
	assert(jv.asBlockComment(1).value[0][] == " comment2 ");
	assert(jv.getComments() == "comment1\ncomment2");
	
	// 末尾にコメント
	jv = builder.parse("200 // end comment");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 200);
	assert(jv.getCommentLength() == 1);
	assert(!jv.isLineComment(0));
	assert(!jv.isBlockComment(0));
	assert(jv.isTrailingComment(0));
	assert(jv.hasTrailingComment());
	assert(jv.asTrailingComment(0)[] == " end comment");
	assert(jv.getComment(0) == "end comment");
	
	// 空コメント
	jv = builder.parse("//\n/*\n*/300");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 300);
	assert(jv.getCommentLength() == 2);
	assert(jv.isLineComment(0));
	assert(!jv.isBlockComment(0));
	assert(!jv.isLineComment(1));
	assert(jv.isBlockComment(1));
	assert(jv.asLineComment(0)[] == "");
	assert(jv.asBlockComment(1).value.length == 2);
	assert(jv.asBlockComment(1)[0] == "");
	assert(jv.asBlockComment(1)[1] == "");
	assert(jv.getComment(1) == "");
	
	// オブジェクト
	jv = builder.parse(`{
		// This is a line comment
		'key1': "value1", // Tailing comment
		/* This is a block comment */
		key2: 123, // Another line comment
		"KEY3": 0x1A3F,
	}`);
	assert(jv.type == Json5Type.object);
	assert(jv.getValue!string("key1") == "value1");
	assert(jv.getValue!int("key2") == 123);
	assert(jv.getValue!ushort("KEY3") == 0x1A3F);
	assert(jv.asObject[0].value.asLineComment(0)[] == " This is a line comment");
	assert(jv.asObject[0].value.asTrailingComment(1) == " Tailing comment");
	assert(jv.asObject[1].value.asBlockComment(0)[0] == " This is a block comment ");
	assert(jv.asObject[1].value.asTrailingComment(1) == " Another line comment");
	assert(jv.asObject[2].value.getCommentLength() == 0);
	assert(jv.asObject.tailingComma);
	assert(!jv.asObject.singleLine);
	
	// オブジェクト シングルライン
	jv = builder.parse(`{ 'key1': "value1" /* COMMENT1 */, key2: 123, "KEY3": 0x1A3F /* COMMENT2 */, }`);
	assert(jv.type == Json5Type.object);
	assert(jv.getValue!string("key1") == "value1");
	assert(jv.getValue!int("key2") == 123);
	assert(jv.getValue!ushort("KEY3") == 0x1A3F);
	assert(jv.asObject[0].value.asTrailingComment(0)[] == " COMMENT1 ");
	assert(jv.asObject[2].value.asTrailingComment(0)[] == " COMMENT2 ");
	assert(jv.asObject.tailingComma);
	assert(jv.asObject.singleLine);
	
	
	// オブジェクト いろんなところにコメント
	jv = builder.parse(`{
		'key1':
			// This is a line comment
			/* This is a block comment */
			"value1",
		key2 /* TEST */ : /* Block comment */ 123 /* Another block comment */,
		
		"KEY3": 0x1A3F
			// TEST COMMENT
		}
	}`);
	assert(jv.type == Json5Type.object);
	assert(jv.getValue!string("key1") == "value1");
	assert(jv.getValue!int("key2") == 123);
	assert(jv.getValue!ushort("KEY3") == 0x1A3F);
	assert(jv.asObject[0].value.asLineComment(0)[] == " This is a line comment");
	assert(jv.asObject[0].value.asBlockComment(1)[0] == " This is a block comment ");
	assert(jv.asObject[1].value.asBlockComment(0)[0] == " TEST ");
	assert(jv.asObject[1].value.asBlockComment(1)[0] == " Block comment ");
	assert(jv.asObject[1].value.asTrailingComment(2) == " Another block comment ");
	assert(jv.asObject[2].value.getCommentLength() == 0);
	assert(!jv.asObject.tailingComma);
	
	// 配列のテスト
	jv = builder.parse("[1, 2, 3]");
	assert(jv.type == Json5Type.array);
	assert(jv.asArray.length == 3);
	assert(jv.getElement!int(0) == 1);
	assert(jv.getElement!int(1) == 2);
	assert(jv.getElement!int(2) == 3);
	assert(jv.asArray.tailingComma == false);
	
	jv = builder.parse("[1, 2, 3,]");
	assert(jv.type == Json5Type.array);
	assert(jv.asArray.length == 3);
	assert(jv.getElement!int(0) == 1);
	assert(jv.getElement!int(1) == 2);
	assert(jv.getElement!int(2) == 3);
	assert(jv.asArray.tailingComma == true);
	
	jv = builder.parse("[1, // comment1\n 2, /* comment2 */ 3, ]");
	assert(jv.type == Json5Type.array);
	assert(jv.asArray.length == 3);
	assert(jv.getElement!int(0) == 1);
	assert(jv.getElement!int(1) == 2);
	assert(jv.getElement!int(2) == 3);
	assert(jv.asArray.tailingComma);
	assert(jv.asArray[0].asTrailingComment(0)[] == " comment1");
	assert(jv.asArray[1].asTrailingComment(0)[] == " comment2 ");
	
	// ネストした配列
	jv = builder.parse("[1, [2, 3,], [4, [5]]]");
	assert(jv.type == Json5Type.array);
	assert(jv.getElement!int(0) == 1);
	assert(jv.asArray.singleLine);
	assert(jv.asArray[1].getElement!int(0) == 2);
	assert(jv.asArray[1].getElement!int(1) == 3);
	assert(jv.asArray[1].asArray.tailingComma);
	assert(jv.asArray[1].asArray.singleLine);
	assert(jv.asArray[2].getElement!int(0) == 4);
	assert(jv.asArray[2].asArray[1].getElement!int(0) == 5);
	
	// 複数行ネストした配列
	jv = builder.parse(`
		[
			1,
			[2, 3,],
			[
				4, [
					5
				]
			]
		]`.chompPrefix("\n").outdent);
	assert(jv.type == Json5Type.array);
	assert(jv.getElement!int(0) == 1);
	assert(!jv.asArray.singleLine);
	assert(jv.asArray[1].getElement!int(0) == 2);
	assert(jv.asArray[1].getElement!int(1) == 3);
	assert(jv.asArray[1].asArray.tailingComma);
	assert(jv.asArray[1].asArray.singleLine);
	assert(jv.asArray[2].getElement!int(0) == 4);
	assert(jv.asArray[2].asArray[1].getElement!int(0) == 5);
	
	// 空配列
	jv = builder.parse("[]");
	assert(jv.type == Json5Type.array);
	assert(jv.asArray.length == 0);
	assert(jv.asArray.tailingComma == false);
	
	// 配列内のコメント
	jv = builder.parse(`
	[
		// LINE COMMENT1
		"abcde",
		// LINE COMMENT2
		12345, // TRAILING COMMMENT2
		/* BLOCK COMMENT3 */
		false, /* TRAILING COMMMENT3 */
	]`.chompPrefix("\n").outdent);
	assert(jv.type == Json5Type.array);
	assert(jv.asArray.length == 3);
	assert(jv.asArray.tailingComma == true);
	assert(jv.asArray[0].asLineComment(0) == " LINE COMMENT1");
	assert(jv.asArray[1].asLineComment(0) == " LINE COMMENT2");
	assert(jv.asArray[1].asTrailingComment(1) == " TRAILING COMMMENT2");
	assert(jv.asArray[2].asBlockComment(0)[0] == " BLOCK COMMENT3 ");
	assert(jv.asArray[2].asTrailingComment(1) == " TRAILING COMMMENT3 ");
	
	// Example from spec.json5.org
	jv = builder.parse(`
		{
		  // comments
		  unquoted: 'and you can quote me on that',
		  singleQuotes: 'I can use "double quotes" here',
		  lineBreaks: "Look, Mom! \
		No \\n's!",
		  hexadecimal: 0xdecaf,
		  leadingDecimalPoint: .8675309, andTrailing: 8675309.,
		  positiveSign: +1,
		  trailingComma: 'in objects', andIn: ['arrays',],
		  "backwardsCompatible": "with JSON",
		}`.chompPrefix("\n").outdent);
	assert(jv.type == Json5Type.object);
	assert(jv.asObject[0].value.getCommentLength() == 1);
	assert(jv.asObject[0].value.getComment(0) == "comments");
	assert(jv.getValue!string("unquoted") == "and you can quote me on that");
	assert(jv.asObject[1].key.quotedStyle == QuotedStyle.unquoted);
	assert(jv.getValue!string("singleQuotes") == `I can use "double quotes" here`);
	assert(jv.getValue!Json5String("singleQuotes").singleQuoted);
	assert(jv.getValue!string("lineBreaks") == "Look, Mom! No \\n's!");
	assert(jv.getValue!uint("hexadecimal") == 0xdecaf);
	assert(jv.getValue!Json5Integer("hexadecimal").hex);
	assert(jv.getValue!real("leadingDecimalPoint").isClose(0.8675309));
	assert(jv.getValue!Json5FloatingPoint("leadingDecimalPoint").leadingDecimalPoint);
	assert(jv.getValue!Json5FloatingPoint("leadingDecimalPoint").precision == 7);
	assert(jv.getValue!real("andTrailing").isClose(8675309.0));
	assert(jv.getValue!Json5FloatingPoint("andTrailing").tailingDecimalPoint);
	assert(jv.getValue!Json5FloatingPoint("andTrailing").precision == 0);
	assert(jv.getValue!int("positiveSign") == 1);
	assert(jv.getValue!Json5Integer("positiveSign").positiveSign);
	assert(jv.getValue!string("trailingComma") == "in objects");
	assert(jv.asObject.tailingComma);
	assert(jv.getValue!Json5Array("andIn")[0].get!string == "arrays");
	assert(jv.getValue!Json5Array("andIn").tailingComma);
	assert(jv.getValue!string("backwardsCompatible") == "with JSON");
}

// 負の数の解析
@safe unittest
{
	import std.math: signbit;
	Json5Builder builder;
	
	// 10進整数
	auto jv = builder.parse("-1");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == -1);
	assert(!jv.asInteger.positiveSign);
	assert(!jv.asInteger.hex);
	jv = builder.parse("-0");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == 0);
	jv = builder.parse("-9223372036854775808");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!long == long.min);
	assertThrown!Exception(builder.parse("-9223372036854775809"));
	assertThrown!Exception(builder.parse("-10000000000000000000"));
	
	// 16進数
	jv = builder.parse("-0x10");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!int == -16);
	assert(jv.asInteger.hex);
	assert(!jv.asInteger.positiveSign);
	jv = builder.parse("-0x8000000000000000");
	assert(jv.type == Json5Type.integer);
	assert(jv.get!long == long.min);
	assertThrown!Exception(builder.parse("-0x8000000000000001"));
	
	// 浮動小数点数
	jv = builder.parse("-1.5");
	assert(jv.type == Json5Type.floating);
	assert(jv.get!double == -1.5);
	assert(jv.asFloatingPoint.precision == 1);
	assert(!jv.asFloatingPoint.positiveSign);
	jv = builder.parse("-.5");
	assert(jv.get!double == -0.5);
	assert(jv.asFloatingPoint.leadingDecimalPoint);
	jv = builder.parse("-1.5e3");
	assert(jv.get!double == -1500.0);
	assert(jv.asFloatingPoint.withExponent);
	jv = builder.parse("-0.0");
	assert(jv.get!double == 0.0);
	assert(signbit(jv.asFloatingPoint.value) == 1);
}

// 負の数の変換と再解析
@safe unittest
{
	static struct Data
	{
		int count;
		double rate;
		long[] values;
	}
	Json5Builder builder;
	
	auto jv = builder.parse(`{count: -1, rate: -1.5, values: [-2, -0x10, 3, +4]}`);
	assert(jv.toStdJson()["count"].integer == -1);
	assert(jv.toStdJson()["rate"].floating == -1.5);
	assert(jv.toStdJson()["values"][1].integer == -16);
	assert(deserializeFromJson!Data(jv) == Data(-1, -1.5, [-2, -16, 3, 4]));
	
	auto app = appender!(char[])();
	builder.toPrettyString(app, jv, "", "");
	assert(builder.deserialize!Data(builder.parse(app.data)) == Data(-1, -1.5, [-2, -16, 3, 4]));
}

// 構文エラーの位置
@safe unittest
{
	// `^` の直後でエラーになる入力と、その位置の行・列を渡す
	void check(string marked, size_t line, size_t col, size_t callerLine = __LINE__)
	{
		Json5Builder builder;
		const index = marked.indexOf('^');
		const msg = collectExceptionMsg(builder.parse(marked[0 .. index] ~ marked[index + 1 .. $]));
		const expected = format(" %d (line = %d, column = %d)", index, line, col);
		assert(msg.endsWith(expected), format("L%d: `%s` does not end with `%s`", callerLine, msg, expected));
	}
	
	// オブジェクト・配列・ルート
	check("{a: 1^x}", 1, 6);
	check("[1^x]", 1, 3);
	check("{a: 1, b: 2^x}", 1, 12);
	check("[null, true^x]", 1, 12);
	check("{a: ^/x}", 1, 5);
	check("{a ^/x: 1}", 1, 4);
	check("[1, ^/x]", 1, 5);
	check("{} ^/x", 1, 4);
	check("[] ^/x", 1, 4);
	check("1 ^/x", 1, 3);
	
	// 入れ子
	check("{b: {a: 1^x}}", 1, 10);
	check("[[1^x]]", 1, 4);
	check("{b: [1, {c: 2^x}]}", 1, 14);
	check("{b: {c: 1}^x}", 1, 11);
	check("[[1]^x]", 1, 5);
	
	// 文字列・引用符付きのキー
	check(`"s" ^/x`, 1, 5);
	check(`'s' ^/x`, 1, 5);
	check(`["\n\u0041\""^x]`, 1, 14);
	check(`['s'^x]`, 1, 5);
	check(`{"a": 's'^x}`, 1, 10);
	check(`{'a': "s"^x}`, 1, 10);
	check("[\"a\\\nb\"^x]", 2, 3);
	check("['a\\\r\nb'^x]", 2, 3);
	
	// コメント
	check("/* c */ ^/x", 1, 9);
	check("{/* c */ a: /* c */ 1^x}", 1, 22);
	check("[/* /* n */ */ 1^x]", 1, 17);
	check("[1 /* c */^x]", 1, 11);
	check("[1 /* c\n */^x]", 2, 4);
	check("[/* c\r\n /* n\r\n */ */ 1^x]", 3, 9);
	check("[1, // c\n 2^x]", 2, 3);
	
	// 改行
	check("{\n  a: 1^x}", 2, 7);
	check("{a:\n 1^x}", 2, 3);
	check("{a\r\n:\r\n 1^x}", 3, 3);
	check("[\r\n1,\r\n2^x]", 3, 2);
	check("{\n} ^/x", 2, 3);
}

// strictな解析でエラーになる入力と、既定の解析結果
@safe unittest
{
	Json5Builder lenient;
	Json5Builder strict;
	strict.strict = true;
	
	string toStr(string src)
	{
		auto app = appender!string();
		lenient.toPrettyString(app, lenient.parse(src), "", "");
		return app.data;
	}
	void check(string src, string expected)
	{
		assertThrown!Exception(strict.parse(src), src);
		assert(toStr(src) == expected, src);
	}
	void checkUndefined(string src)
	{
		assertThrown!Exception(strict.parse(src), src);
		assert(lenient.parse(src).type == Json5Type.undefined, src);
	}
	
	// 値がない・値の後ろに余分な文字がある
	foreach (src; ["", "  ", "// c", "xyz"])
		checkUndefined(src);
	check("1x", "1");
	check("nullx", "null");
	check("{} {}", "{}");
	check("1,", "1");
	check("[]]", "[]");
	check("0x1.5", ".5");
	
	// 閉じ忘れ
	foreach (src; ["{", "{a:", "{a:1", "{a:1,", "[", "[1", "[1,", "[[1]", "{a:{b:1}", "/* c", "{a:1 /* c"])
		checkUndefined(src);
	check(`"abc`, `"abc"`);
	check(`'abc`, `'abc'`);
	assertThrown!Exception(strict.parse("1 /* c"));
	assert(lenient.parse("1 /* c").get!int == 1);
	
	// 数値
	check("1.2.3", "1.2");
	check("1..2", "1.0");
	check("01", "1");
	check("-01", "-1");
	check("00", "0");
	check("010.5", "10.5");
	
	// 文字列
	check("\"a\nb\"", `"a\nb"`);
	check("'a\rb'", `'a\nb'`);
	check(`"\1"`, `"1"`);
	check(`"\01"`, `"\u00001"`);
	check(`'\x4'`, `'x4'`);
	check(`"\xZZ"`, `"xZZ"`);
	
	// キー・入れ子のコメント
	check("{1a: 1}", "{ 1a: 1 }");
	assertThrown!Exception(strict.parse("/* a /* b */ c */ 1"));
	assert(lenient.parse("/* a /* b */ c */ 1").get!int == 1);
	
	// エラー位置
	assert(collectExceptionMsg(strict.parse("{a: [1,\n 2")).endsWith(" 10 (line = 2, column = 3)"));
	assert(collectExceptionMsg(strict.parse("{a: 1")).endsWith(" 5 (line = 1, column = 6)"));
	assert(collectExceptionMsg(strict.parse("1 x")).endsWith(" 2 (line = 1, column = 3)"));
	assert(collectExceptionMsg(strict.parse("\nxyz")).endsWith(" 1 (line = 2, column = 1)"));
}

// 正しい入力は、strictでも既定と同じ結果になる
@safe unittest
{
	Json5Builder lenient;
	Json5Builder strict;
	strict.strict = true;
	
	foreach (src; ["0", "-0", "0.5", ".5", "5.", "+.5", "10", "1e10", "0x0F", "-0x10", "NaN", "-Infinity",
		"null", "true", "false", " \t\r\n1\r\n", "1 // c", "/* c */ 1 /* d */", "/* c\n */ 1 /* d\n */", "1 /**/",
		`"a"`, `'a'`, `"\0"`, `"\0a"`, `"\'\"\n\u0041"`, "\"a\\\nb\"", "'a\\\r\nb'", "\"a\tb\"", `""`,
		"{}", "[]", "{a: 1,}", "[1,]", `{"a": 1, 'b': 2, $_c1: 3}`, `{"1a": 1}`, "{a: 1, a: 2}",
		"{a: 1, // c\n b: [1, {c: 2}] /* d */}", "[\n\t1,\n\t2\n]"])
	{
		auto app1 = appender!string();
		auto app2 = appender!string();
		lenient.toPrettyString(app1, lenient.parse(src));
		strict.toPrettyString(app2, strict.parse(src));
		assert(app1.data == app2.data, src);
	}
}

// NaN・Infinityの解析
@safe unittest
{
	import std.math: isNaN;
	Json5Builder builder;
	
	void check(in char[] literal, double expected, bool positiveSign)
	{
		void checkValue(Json5Value jv)
		{
			assert(jv.type == Json5Type.floating);
			assert(isNaN(expected) ? isNaN(jv.get!double) : jv.get!double == expected);
			assert(jv.asFloatingPoint.positiveSign == positiveSign);
		}
		// ルート、オブジェクト、配列で解析処理が分かれているため、それぞれ確認する
		checkValue(builder.parse(literal));
		checkValue(builder.parse("{a: " ~ literal ~ ", b: 1}").asObject["a"]);
		checkValue(builder.parse("[1, " ~ literal ~ "/* comment */]").asArray[1]);
	}
	check("NaN", double.nan, false);
	check("+NaN", double.nan, true);
	check("-NaN", double.nan, false);
	check("Infinity", double.infinity, false);
	check("+Infinity", double.infinity, true);
	check("-Infinity", -double.infinity, false);
}

// 不正な数値の解析
@safe unittest
{
	Json5Builder builder;
	
	foreach (str; ["- 1", "-", "+", "I", "N", "Inf", "Nope", "nan", "-infinity", "0x", "-0x", "0xg"])
	{
		assertThrown!Exception(builder.parse(str));
		assertThrown!Exception(builder.parse("{a: " ~ str ~ "}"));
		assertThrown!Exception(builder.parse("[" ~ str ~ "]"));
	}
	assertThrown!Exception(builder.parse("[NaNx]"));
	assertThrown!Exception(builder.parse("[Infinityx]"));
}

// NaN・Infinityの文字列化
@safe unittest
{
	Json5Builder builder;
	
	void check(double value, string expected, string expectedWithSign)
	{
		string toStr(Json5FloatingPoint fpVal)
		{
			auto app = appender!string();
			builder._putPrettyStringJsonFloatingPointImpl(app, fpVal);
			return app.data;
		}
		Json5FloatingPoint fpVal;
		fpVal.value = value;
		assert(toStr(fpVal) == expected);
		fpVal.precision = 2;
		assert(toStr(fpVal) == expected);
		fpVal.withExponent = true;
		assert(toStr(fpVal) == expected);
		fpVal.positiveSign = true;
		assert(toStr(fpVal) == expectedWithSign);
	}
	check(double.nan, "NaN", "+NaN");
	check(-double.nan, "NaN", "+NaN");
	check(double.infinity, "Infinity", "+Infinity");
	check(-double.infinity, "-Infinity", "-Infinity");
}

// NaN・Infinityの変換と再解析
@safe unittest
{
	import std.math: isNaN;
	static struct Data
	{
		double a;
		double[] b;
	}
	Json5Builder builder;
	
	auto jv = builder.parse(`{a: NaN, b: [Infinity, -Infinity, +Infinity]}`);
	assert(isNaN(jv.toStdJson()["a"].floating));
	assert(jv.toStdJson()["b"][1].floating == -double.infinity);
	
	void check(in Data dat)
	{
		assert(isNaN(dat.a));
		assert(dat.b == [double.infinity, -double.infinity, double.infinity]);
	}
	check(builder.deserialize!Data(jv));
	
	auto app = appender!(char[])();
	builder.toPrettyString(app, jv, "", "");
	check(builder.deserialize!Data(builder.parse(app.data)));
}

@system unittest
{
	Json5Builder builder;
	Json5Value jv;
	
	auto app = appender!(char[])();
	
	jv = builder.make(123);
	builder._putPrettyStringJsonIntegerImpl(app, jv.asInteger);
	assert(app.data == "123");
	app.shrinkTo(0);
	
	jv.asInteger.positiveSign = true;
	builder._putPrettyStringJsonIntegerImpl(app, jv.asInteger);
	assert(app.data == "+123");
	app.shrinkTo(0);
	
	jv.asInteger.hex = true;
	builder._putPrettyStringJsonIntegerImpl(app, jv.asInteger);
	assert(app.data == "+0x7B");
	app.shrinkTo(0);
	
	jv.asInteger.positiveSign = false;
	builder._putPrettyStringJsonIntegerImpl(app, jv.asInteger);
	assert(app.data == "0x7B");
	app.shrinkTo(0);
	
	jv.asInteger.positiveSign = false;
	jv.asInteger.value = -123;
	builder._putPrettyStringJsonIntegerImpl(app, jv.asInteger);
	assert(app.data == "-0x7B");
	app.shrinkTo(0);
	
	jv.asInteger.value = 0x123456789;
	builder._putPrettyStringJsonIntegerImpl(app, jv.asInteger);
	assert(app.data == "0x0000000123456789");
	app.shrinkTo(0);
	
	
	jv = builder.make(Json5UInteger(123));
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "123");
	app.shrinkTo(0);
	
	jv.asUInteger.positiveSign = true;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "+123");
	app.shrinkTo(0);
	
	jv.asUInteger.hex = true;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "+0x7B");
	app.shrinkTo(0);
	
	jv.asUInteger.positiveSign = false;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "0x7B");
	app.shrinkTo(0);
	
	jv.asUInteger.value = 0x123;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "0x0123");
	app.shrinkTo(0);
	
	jv.asUInteger.value = 0x1234;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "0x1234");
	app.shrinkTo(0);
	
	jv.asUInteger.value = 0x12345678;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "0x12345678");
	app.shrinkTo(0);
	
	jv.asUInteger.value = 0x123456789;
	builder._putPrettyStringJsonUIntegerImpl(app, jv.asUInteger);
	assert(app.data == "0x0000000123456789");
	app.shrinkTo(0);
	
	
	jv = builder.make(123.5);
	builder._putPrettyStringJsonFloatingPointImpl(app, jv.asFloatingPoint);
	assert(app.data == "123.5");
	app.shrinkTo(0);
	
	jv.asFloatingPoint.positiveSign = true;
	builder._putPrettyStringJsonFloatingPointImpl(app, jv.asFloatingPoint);
	assert(app.data == "+123.5");
	app.shrinkTo(0);
	
	jv.asFloatingPoint.withExponent = true;
	builder._putPrettyStringJsonFloatingPointImpl(app, jv.asFloatingPoint);
	assert(app.data == "+1.235e+2");
	app.shrinkTo(0);
	
	jv.asFloatingPoint.precision = 6;
	builder._putPrettyStringJsonFloatingPointImpl(app, jv.asFloatingPoint);
	assert(app.data == "+1.235000e+2");
	app.shrinkTo(0);
}

@system unittest
{
	Json5Builder builder;
	Json5Value jv;
	auto app = appender!(char[])();
	
	jv = builder.parse(`
		{
		  // comments
		  unquoted: 'and you can quote me on that',
		  singleQuotes: 'I can use "double quotes" here',
		  lineBreaks: "Look, Mom! \
		No \\n's!",
		  hexadecimal: 0xdecaf,
		  leadingDecimalPoint: .8675309, andTrailing: 8675309.,
		  positiveSign: +1,
		  trailingComma: 'in objects', andIn: ['arrays',],
		  "backwardsCompatible": "with JSON",
		}`.chompPrefix("\n").outdent);
	builder.toPrettyString(app, jv, "  ", "\n", Json5Options.escapeNonAscii);
	auto expected = `
		{
		  // comments
		  unquoted: 'and you can quote me on that',
		  singleQuotes: 'I can use "double quotes" here',
		  lineBreaks: "Look, Mom! No \\n's!",
		  hexadecimal: 0x000DECAF,
		  leadingDecimalPoint: .8675309,
		  andTrailing: 8675309.,
		  positiveSign: +1,
		  trailingComma: 'in objects',
		  andIn: [ 'arrays', ],
		  "backwardsCompatible": "with JSON",
		}`.chompPrefix("\n").outdent;
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
	app.shrinkTo(0);
	
	jv = builder.parse(`{ 'key1': "value1" /* COMMENT1 */, /* COMMENT2 */ key2: 123, "KEY3": 0x1A3F /* COMMENT3 */, }`);
	builder.toPrettyString(app, jv, "  ", "\n");
	expected = `{ 'key1': "value1" /* COMMENT1 */, /* COMMENT2 */ key2: 123, "KEY3": 0x1A3F /* COMMENT3 */, }`;
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
	app.shrinkTo(0);
	
	jv = builder.make(["test": builder.undefinedValue, "test2": builder.make("TEST2")]);
	builder.toPrettyString(app, jv, "  ", "\n");
	expected = "{\n  \"test2\": \"TEST2\"\n}";
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
	app.shrinkTo(0);
	
}

@("json5 creation.")
@system unittest
{
	Json5Builder builder;
	Json5Value jv;
	Json5Value jv2;
	
	
	jv = builder.make([
		builder.make("TEST1"),
		builder.make("TEST2"),
		builder.make([
			"test1": builder.make(1)
		])
	]);
	jv2 = builder.deepCopy(jv);
	assert(jv2.asArray.value.ptr !is jv.asArray.value.ptr);
	assert(jv2.asArray[0].asString[] == "TEST1");
	assert(jv2.asArray.value.ptr !is jv.asArray.value.ptr);
	assert(jv2.asArray[2].asObject.value.items.ptr !is jv.asArray[2].asObject.value.items.ptr);
	assert(jv2.asArray[2].asObject[0].key.value[] == "test1");
	assert(jv2.asArray[2].asObject[0].value.asInteger.value == 1);
}

@system unittest
{
	import std.datetime: SysTime, DateTime;
	Json5Builder builder;
	Json5Value jv;
	auto app = appender!(char[])();
	
	@kind("Data1") struct Data1
	{
		int a;
		int b;
	}
	auto dat1 = Data1(1, 3);
	jv = builder.serialize(dat1);
	builder.toPrettyString(app, jv, "  ", "\n");
	auto expected = `
	{
	  "a": 1,
	  "b": 3
	}`.chompPrefix("\n").outdent;
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
	app.shrinkTo(0);
	auto dat1b = builder.deserialize!Data1(builder.parse(expected));
	assert(dat1b.a == dat1.a);
	assert(dat1b.b == dat1.b);
	
	alias ST = SumType!(Data1, int);
	struct Data2
	{
		Json5Value val1;
		StdJsonValue val2;
		int a;
		@name("float_b") float b;
		bool c;
		void* voidData; // ignore as undefined
		immutable(ubyte)[] bin;
		typeof(null) nul;
		string[] strlist;
		string[string] aa;
		Tuple!(int, string) tp;
		@converterSysTime SysTime tim1;
		@converter!(SysTime, StdJsonValue)(
			(src) @safe => SysTime.fromISOExtString(src.str),
			(src) @safe => StdJsonValue(src.toISOExtString())
		) SysTime tim2;
		@converter!(SysTime, Json5Value)(
			(src) @safe => SysTime.fromISOExtString(src.get!string),
			(src) @safe => makeJson(src.toISOExtString())
		) SysTime tim3;
		@converter!(SysTime, immutable(ubyte)[])(
			(src) @trusted => SysTime.fromISOExtString(cast(string)src),
			(src) @trusted => cast(immutable(ubyte)[])(src.toISOExtString())
		) SysTime tim4;
		static struct DataA
		{
			int a;
			Json5Value toJson(ref Json5Builder b) const @safe => b.make(a);
			static DataA fromJson(in Json5Value jv) @safe => DataA(jv.get!int);
		}
		DataA dataA;
		static assert(hasConvertJsonMethodA!DataA);
		static struct DataB
		{
			int a;
			Json5Value toJson() const @safe => makeJson(a);
			static DataB fromJson(in Json5Value jv) @safe => DataB(jv.get!int);
		}
		DataB dataB;
		static assert(hasConvertJsonMethodB!DataB);
		static struct DataC
		{
			int a;
			StdJsonValue toJson() const @safe => StdJsonValue(a);
			static DataC fromJson(in StdJsonValue jv) @safe => DataC(jv.get!int);
		}
		DataC dataC;
		static struct DataD
		{
			int a;
			immutable(ubyte)[] toBinary() const @trusted => (cast(immutable(ubyte)*)&a)[0..4];
			static DataD fromBinary(immutable(ubyte)[] bin) @trusted => DataD(*cast(int*)bin.ptr);
		}
		DataD dataD;
		static assert(hasConvertJsonBinaryMethodA!DataD);
		static struct DataE
		{
			int a;
			immutable(ubyte)[] toRepresentation() const @trusted => (cast(immutable(ubyte)*)&a)[0..4];
			static DataE fromRepresentation(immutable(ubyte)[] bin) @trusted => DataE(*cast(int*)bin.ptr);
		}
		DataE dataE;
		static assert(hasConvertJsonBinaryMethodB!DataE);
		static struct DataF
		{
			int a;
			string toRepresentation() const @safe => to!string(a);
			static DataF fromRepresentation(string str) @safe => DataF(to!int(str));
		}
		DataF dataF;
		static assert(hasConvertJsonBinaryMethodC!DataF);
		ST stVal1;
		ST stVal2;
	}
	auto dat2 = Data2(builder.deepCopy(jv), StdJsonValue.emptyObject, 1, 2, true, null,
		[1,2,3,4], null, ["a", "b"], ["t1":"t2"], tuple(10, "aaa"),
		SysTime(DateTime(2000, 1, 1)), SysTime(DateTime(2001, 1, 1)),
		SysTime(DateTime(2002, 1, 1)), SysTime(DateTime(2004, 1, 1)),
		Data2.DataA(10), Data2.DataB(12), Data2.DataC(14),
		Data2.DataD(20), Data2.DataE(22), Data2.DataF(24),
		ST(Data1(1, 2)), ST(16));
	jv = builder.serialize(dat2);
	assert(jv.asObject["voidData"].type == Json5Type.undefined);
	builder.toPrettyString(app, jv, "  ", "\n");
	expected = `
	{
	  "val1": {
	    "a": 1,
	    "b": 3
	  },
	  "val2": {},
	  "a": 1,
	  "float_b": 2.0,
	  "c": true,
	  "bin": "AQIDBA",
	  "nul": null,
	  "strlist": [
	    "a",
	    "b"
	  ],
	  "aa": {
	    "t1": "t2"
	  },
	  "tp": [
	    10,
	    "aaa"
	  ],
	  "tim1": "2000-01-01T00:00:00",
	  "tim2": "2001-01-01T00:00:00",
	  "tim3": "2002-01-01T00:00:00",
	  "tim4": "MjAwNC0wMS0wMVQwMDowMDowMA",
	  "dataA": 10,
	  "dataB": 12,
	  "dataC": 14,
	  "dataD": "FAAAAA",
	  "dataE": "FgAAAA",
	  "dataF": "24",
	  "stVal1": {
	    "$type": "Data1",
	    "a": 1,
	    "b": 2
	  },
	  "stVal2": 16
	}`.chompPrefix("\n").outdent;
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
	app.shrinkTo(0);
	Data2 dat2b;
	builder.deserialize(builder.parse(expected), dat2b);
	jv = builder.serialize(dat2);
	builder.toPrettyString(app, jv, "  ", "\n");
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
	
}

@system unittest
{
	import std.datetime: SysTime, DateTime;
	Json5Builder builder;
	Json5Value jv;
	auto app = appender!(char[])();
	
	@kind("Data1") struct Data1
	{
		@comment(" TEST")
		int a = 1;
		@integralFormat(false, true)
		int b = 3;
		@unquotedKey @singleQuotedStr
		string txt = "TEST";
		struct A {int a = 10; int b = 20;}
		@unquotedKey @singleLineObj
		A objA;
		@floatingPointFormat(true)
		double c = 0.5;
		@arrayFormat(true, false)
		int[2] ary = [1,2];
		@unquotedKey @singleLineObj struct B { int a = 32; int b = 43; }
		B objB;
	}
	auto expected = `
	{
	  // TEST
	  "a": 1,
	  "b": 0x03,
	  txt: 'TEST',
	  objA: { "a": 10, "b": 20 },
	  "c": .5,
	  "ary": [
	    1,
	    2,
	  ],
	  "objB": { a: 32, b: 43 }
	}`.chompPrefix("\n").outdent;
	auto dat1 = Data1.init;
	static assert(hasAttrJson5Comment!(dat1.tupleof[0]));
	static assert(hasAttrJson5StringFormat!(dat1.tupleof[2]));
	static assert(hasAttrJson5KeyQuotedStyle!(dat1.tupleof[2]));
	jv = builder.serialize(dat1);
	builder.toPrettyString(app, jv, "  ", "\n");
	assert(app.data == expected, "Result:\n" ~ app.data ~ "\nExpected:\n" ~ expected);
}

@system unittest
{
	struct Data1
	{
		@singleLineAry
		@ignoreIf!((in int[] ary) => ary.length == 0)
		@ignoreIf!((int[] ary, const(Json5Value) jv) => jv.asObject["ary"].asArray.value.length == 0)
		int[] ary;
	}
	auto dat1 = Data1([1,2]);
	auto str1 = dat1.serializeToJsonString();
	assert(str1 == "{\n\t\"ary\": [ 1, 2 ]\n}");
	
	auto dat2 = Data1([]);
	auto str2 = dat2.serializeToJsonString();
	assert(str2 == "{}");
	
	static assert(hasIgnoreIf!(Data1.ary, int[], const(Json5Value)));
	auto dat3 = Data1([1,2]);
	parseJson(`{"ary": []}`).deserializeFromJson(dat3);
	assert(dat3.ary == [1, 2]);
	
	@unquotedKey struct Data4
	{
		string name;
		
		@ignoreIf!((in Data4[] ary) => ary.length == 0)
		@singleLineObj
		Data4[] data;
	}
	auto dat4 = Data4("test", [Data4("test1"), Data4("test2")]);
	auto str4 = dat4.serializeToJsonString();
	assert(str4 == `
	{
		name: "test",
		data: [
			{ name: "test1" },
			{ name: "test2" }
		]
	}`.outdent.chompPrefix("\n"));
	
	struct Data5
	{
		@singleLineAry @singleQuotedStr string[] ary1;
		@singleLineAry @integralFormat(true, false) int[] ary2;
		@singleLineAry @integralFormat(false, true) uint[] ary3;
		@singleLineAry @floatingPointFormat(false, false, false, false, 3) double[] ary4;
	}
	auto dat5 = Data5(["a", "b"], [1, 2], [0xab, 0xcd], [1.2, 3.4]);
	auto str5 = dat5.serializeToJsonString();
	assert(str5 == `
	{
		"ary1": [ 'a', 'b' ],
		"ary2": [ +1, +2 ],
		"ary3": [ 0xAB, 0xCD ],
		"ary4": [ 1.200, 3.400 ]
	}`.outdent.chompPrefix("\n"));
}

// @value UDA must be applied during serialize (not the runtime field value)
@safe unittest
{
	struct A
	{
		@value(999) int a = 5;
	}
	A dat;
	auto str = serializeToJsonString(dat);
	assert(str == `
	{
		"a": 999
	}`.outdent.chompPrefix("\n"));
	auto jv = parseJson(str);
	assert(jv.getValue!int("a") == 999);
	
	// Multiple fields: only @value fields are forced
	struct B
	{
		@value(42) int x = 1;
		int y = 2;
		@value("fixed") string z = "runtime";
	}
	B datB;
	auto jvB = serializeToJson(datB);
	assert(jvB.getValue!int("x") == 42);
	assert(jvB.getValue!int("y") == 2);
	assert(jvB.getValue!string("z") == "fixed");
}

// update() must compile and work for plain structs (no UDAs)
@safe unittest
{
	struct A
	{
		int a;
		string b;
	}
	Json5Builder builder;
	Json5Value jv = builder.parse(`{}`);
	A dat = A(1, "x");
	builder.update(jv, dat);
	assert(jv.getValue!int("a") == 1);
	assert(jv.getValue!string("b") == "x");
	
	// Value overwrite of existing keys
	jv = builder.parse(`{ a: 0, b: "old", /* keep */ c: 99 }`);
	builder.update(jv, A(42, "new"));
	assert(jv.getValue!int("a") == 42);
	assert(jv.getValue!string("b") == "new");
}

// udpate() preserve comments, extra keys, and formatting
@safe unittest
{
	import std.algorithm : canFind;
	import std.array : appender;
	
	struct Config
	{
		int port;
		string host;
	}
	
	Json5Builder builder;
	// Human-edited JSON5 with comments, hex, single-quoted string, unquoted keys,
	// trailing comma, and a key that is not a field of Config.
	auto jv = builder.parse(`
	{
		// server listen port
		port: 0x1F90, // default 8080
		host: 'localhost',
		/* retained by update */
		debug: true,
	}`.outdent.chompPrefix("\n"));
	
	builder.update(jv, Config(9090, "api.example.com"));
	
	// Values updated
	assert(jv.getValue!int("port") == 9090);
	assert(jv.getValue!string("host") == "api.example.com");
	
	// Keys not present on the struct are retained
	assert(jv.getValue!bool("debug") == true);
	
	// Formatting flags on updated fields are retained (in-place value write)
	assert(jv.getValue!Json5Integer("port").hex);
	assert(jv.getValue!Json5String("host").singleQuoted);
	
	// Comments on updated / retained members survive
	// asObject order follows parse order: port, host, debug
	assert(jv.asObject[0].key.value[] == "port");
	assert(jv.asObject[0].value.asLineComment(0)[] == " server listen port");
	assert(jv.asObject[0].value.asTrailingComment(1)[] == " default 8080");
	assert(jv.asObject[1].key.value[] == "host");
	assert(jv.asObject[2].key.value[] == "debug");
	assert(jv.asObject[2].value.asBlockComment(0)[0][] == " retained by update ");
	
	// Object-level formatting retained
	assert(jv.asObject.tailingComma);
	
	// Pretty-print still contains comments (round-trip intent)
	auto app = appender!string();
	builder.toPrettyString(app, jv);
	auto outStr = app.data;
	assert(outStr.canFind("server listen port"));
	assert(outStr.canFind("default 8080"));
	assert(outStr.canFind("retained by update"));
	assert(outStr.canFind("9090") || outStr.canFind("0x2382")); // value present (hex may be kept)
	assert(outStr.canFind("api.example.com"));
	assert(outStr.canFind("debug"));
}

// update(): coverage for primitives, arrays, AA, type change, and @value
@safe unittest
{
	Json5Builder builder;
	
	// --- primitives (in-place when type matches) ---
	auto jv = builder.parse(`0x10`);
	assert(jv.asInteger.hex);
	builder.update(jv, 32);
	assert(jv.get!long == 32);
	assert(jv.asInteger.hex); // format flag kept
	
	jv = builder.parse(`'old'`);
	assert(jv.asString.singleQuoted);
	builder.update(jv, "new");
	assert(jv.get!string == "new");
	assert(jv.asString.singleQuoted);
	
	jv = builder.parse(`true`);
	builder.update(jv, false);
	assert(jv.get!bool == false);
	
	jv = builder.parse(`1.5`);
	builder.update(jv, 2.5);
	assert(jv.get!double == 2.5);
	
	jv = builder.parse(`null`);
	builder.update(jv, null);
	assert(jv.type == Json5Type.nullfied);
	
	// --- type change: node is replaced ---
	jv = builder.parse(`123`);
	assert(jv.type == Json5Type.integer);
	builder.update(jv, "now-a-string");
	assert(jv.get!string == "now-a-string");
	assert(jv.type == Json5Type.string);
	
	// --- arrays ---
	jv = builder.parse(`[1, 2, 3]`);
	builder.update(jv, [10, 20]);
	assert(jv.getElement!int(0) == 10);
	assert(jv.getElement!int(1) == 20);
	assert(jv.asArray.length == 2);
	
	// --- associative arrays ---
	jv = builder.parse(`{ a: 1, b: 2 }`);
	int[string] aa = ["a": 100, "c": 300];
	builder.update(jv, aa);
	assert(jv.getValue!int("a") == 100);
	assert(jv.getValue!int("c") == 300);
	// key only in original is retained
	assert(jv.getValue!int("b") == 2);
	
	// --- struct with @value forces fixed serialized value ---
	struct WithValue
	{
		@value(999) int a = 5;
		int b = 1;
	}
	jv = builder.parse(`{ a: 0, b: 0 }`);
	builder.update(jv, WithValue.init);
	assert(jv.getValue!int("a") == 999);
	assert(jv.getValue!int("b") == 1);
	
	// --- empty object receives all struct fields ---
	struct Pair { int x; int y; }
	jv = builder.parse(`{}`);
	builder.update(jv, Pair(7, 8));
	assert(jv.getValue!int("x") == 7);
	assert(jv.getValue!int("y") == 8);
}

// 値とカンマの間に改行があっても、余分な要素を作らない
@system unittest
{
	import std.exception: assertThrown;
	foreach (strict; [false, true])
	{
		Json5Builder builder;
		builder.strict = strict;
		void check(string expected, string[] sources...)
		{
			foreach (src; sources)
				assert(builder.parse(src).toStdJson() == builder.parse(expected).toStdJson(), src);
		}
		check("[1,2]", "[1\n,2]", "[1\r\n,2]", "[1\n\n\t,\n2]", "[1 // a\n,2]", "[1 /*a*/\n,2]",
			"[1\n// a\n,2]", "[1\n/*a*/,2]", "[1\n, // a\n2]", "[1 // a\n, // b\n2]");
		check("[1]", "[1\n]", "[1\n,]", "[1\n/*a*/,\n]");
		check("[[1],{x:1},'s',null]", "[[1\n]\n,{x:1\n}\n,'s'\n,null\n]");
		check("{a:1,b:2}", "{a:1\n,b:2}", "{a:1\r\n,b:2}", "{a:1\n\n\t,\nb:2}", "{a:1 // a\n,b:2}",
			"{a:1\n// a\n,b:2}", "{a:1\n/*a*/,b:2}", "{a:1\n, // a\nb:2}");
		check("{a:1}", "{a:1\n}", "{a:1\n,}");
		check("{a:{x:1},b:[1],c:3}", "{a:{x:1\n}\n,b:[1\n]\n,c:3}");
		
		foreach (src; ["[1\n2]", "[1\n,,2]", "[\n,1]", "{a:1\nb:2}", "{a:1\n,,b:2}", "{\n,a:1}"])
			assertThrown!Exception(builder.parse(src), src);
		
		// 改行で値が確定するため、改行より後のコメントは次の要素に付く
		auto jv = builder.parse("[1 // a\n/*b*/, // c\n2]");
		assert(jv.asArray.length == 2);
		assert(jv.asArray[0].getCommentLength == 1);
		assert(jv.asArray[0].asTrailingComment(0) == " a");
		assert(jv.asArray[1].getCommentLength == 2);
		assert(jv.asArray[1].asBlockComment(0)[0] == "b");
		assert(jv.asArray[1].asLineComment(1) == " c");
		jv = builder.parse("{a:1 // a\n/*b*/, // c\nb:2}");
		assert(jv.asObject.length == 2);
		assert(jv.asObject[0].value.getCommentLength == 1);
		assert(jv.asObject[0].value.asTrailingComment(0) == " a");
		assert(jv.asObject[1].value.getCommentLength == 2);
		assert(jv.asObject[1].value.asBlockComment(0)[0] == "b");
		assert(jv.asObject[1].value.asLineComment(1) == " c");
	}
}
version (unittest)
{
	// strictの有無を指定してデシリアライズする
	private T deserializeForTest(T)(string src, bool strict) @safe
	{
		Json5Builder builder;
		builder.strict = strict;
		return builder.deserialize!T(builder.parse(src));
	}
}

// 整数を基にした列挙型は、メンバーの名前からも変換できる
@safe unittest
{
	import std.exception: assertThrown, collectExceptionMsg;
	enum Color { red, blue, azure = blue }
	static struct Proxy
	{
		static string to(Color v) @safe => v == Color.red ? "R" : "B";
		static Color from(string v) @safe => v == "R" ? Color.red : Color.blue;
	}
	static struct Data
	{
		Color single = Color.blue;
		Color[] list;
		Color[string] map;
		@convBy!Proxy Color proxied;
	}
	foreach (strict; [false, true])
	{
		assert(deserializeForTest!Color("'blue'", strict) == Color.blue);
		assert(deserializeForTest!Color("'azure'", strict) == Color.blue);
		assert(deserializeForTest!Color("1", strict) == Color.blue);
		assert(deserializeForTest!Color("null", strict) == Color.red);
		immutable src = "{single: 'red', list: ['blue', 1, 'red'], map: {k: 'blue'}, proxied: 'B'}";
		assert(deserializeForTest!Data(src, strict)
			== Data(Color.red, [Color.blue, Color.blue, Color.red], ["k": Color.blue], Color.blue));
	}
	// 一致しない名前
	foreach (src; ["'green'", "'Blue'", "'blue '", "'1'", "''"])
	{
		assert(deserializeForTest!Color(src, false) == Color.red, src);
		assertThrown!Exception(deserializeForTest!Color(src, true), src);
		
		Json5Builder builder;
		auto dst = Color.blue;
		assert(builder.deserialize(builder.parse(src), dst), src);
		assert(dst == Color.red, src);
		builder.strict = true;
		assert(!builder.deserialize(builder.parse(src), dst), src);
	}
	assert(deserializeForTest!Color("'green'", true).collectExceptionMsg
		== "Color does not have a member named 'green'");
}

// 種類の異なる値は、既定では規定値とし、strictでは例外またはfalseになる
@safe unittest
{
	import std.exception: assertThrown;
	import std.typecons: Tuple, tuple;
	
	static struct Point { int x = 7; }
	static class PointClass { int x = 7; }
	static struct Data(T) { T m; }
	enum Color { red, blue }
	
	void check(T)(T expected, string[] values...)
	{
		foreach (v; values)
		{
			immutable src = "{m: " ~ v ~ "}";
			assert(deserializeForTest!(Data!T)(src, false).m == expected, src);
			assertThrown!Exception(deserializeForTest!(Data!T)(src, true), src);
			
			Json5Builder builder;
			Data!T dst;
			assert(builder.deserialize(builder.parse(src), dst), src);
			builder.strict = true;
			assert(!builder.deserialize(builder.parse(src), dst), src);
		}
	}
	check(Point.init, "1", "1.5", "true", "'a'", "''", "[]", "[1]");
	check((string[]).init, "1", "1.5", "true", "'a'", "''", "{}", "{x: 1}");
	check((int[string]).init, "1", "1.5", "true", "'a'", "''", "[]", "[1]");
	check(tuple(0, ""), "1", "1.5", "true", "'a'", "''", "{}", "{x: 1, y: 2}", "null", "[]");
	check(tuple(1, ""), "[1]");
	check(0, "true", "'a'", "[1]", "{x: 1}");
	check(Color.red, "'green'");
	check(false, "1.5", "[1]");
	check("", "1", "true", "{x: 1}");
	check((immutable(ubyte)[]).init, "1", "[1]");
	check(SumType!(int, string).init, "1.5", "true", "{x: 1}");
	// 入れ子の要素の種類が異なる場合
	check([Point(1), Point.init], "[{x: 1}, 1]");
	check(["a": [1], "b": (int[]).init], "{a: [1], b: 1}");
	check(tuple(1, Point.init), "[1, 2]");
	// インスタンスを生成しないため、参照がnullのクラスには書き込めない
	foreach (src; ["1", "'a'", "[1]", "{x: 1}"])
	{
		assert(deserializeForTest!PointClass(src, false) is null, src);
		assertThrown!Exception(deserializeForTest!PointClass(src, true), src);
		assert(deserializeForTest!(PointClass[])("[" ~ src ~ "]", false)[0] is null, src);
		assertThrown!Exception(deserializeForTest!(PointClass[])("[" ~ src ~ "]", true), src);
	}
}

// 不正なBase64URLの文字列は、既定では規定値とし、strictでは例外またはfalseになる
@safe unittest
{
	import std.base64: Base64Exception;
	import std.exception: assertThrown;
	
	static struct ViaBinary
	{
		size_t len = 100;
		immutable(ubyte)[] toBinary() const @safe => new immutable(ubyte)[len];
		static ViaBinary fromBinary(immutable(ubyte)[] bin) @safe => ViaBinary(bin.length);
	}
	static struct ViaRepresentation
	{
		size_t len = 100;
		immutable(ubyte)[] toRepresentation() const @safe => new immutable(ubyte)[len];
		static ViaRepresentation fromRepresentation(immutable(ubyte)[] bin) @safe
			=> ViaRepresentation(bin.length);
	}
	static assert(hasConvertJsonBinaryMethodA!ViaBinary);
	static assert(hasConvertJsonBinaryMethodB!ViaRepresentation);
	static struct Data
	{
		immutable(ubyte)[] bin = [1];
		ViaBinary via;
		ViaRepresentation rep;
	}
	
	foreach (v; ["'A'", "'AAAAA'", `'AA\u0000A'`, "'A?'", "'AA=='"])
	{
		foreach (name; ["bin", "via", "rep"])
		{
			immutable src = "{" ~ name ~ ": " ~ v ~ "}";
			Data expected;
			if (name == "bin")
				expected.bin = null;
			assert(deserializeForTest!Data(src, false) == expected, src);
			assertThrown!Base64Exception(deserializeForTest!Data(src, true), src);
			
			Json5Builder builder;
			Data dst;
			assert(builder.deserialize(builder.parse(src), dst), src);
			builder.strict = true;
			assert(!builder.deserialize(builder.parse(src), dst), src);
		}
	}
	// 正しい文字列は、strictによらず変換できる
	foreach (strict; [false, true])
	{
		immutable src = "{bin: 'AQID', via: 'AQI', rep: ''}";
		assert(deserializeForTest!Data(src, strict) == Data([1, 2, 3], ViaBinary(2), ViaRepresentation(0)));
	}
}
// strictでも、変換できる値と、値がないことを表すnullは例外にしない
@safe unittest
{
	import std.exception: assertThrown, collectExceptionMsg;
	import std.typecons: Tuple, tuple;
	
	static struct Point { int x = 7; }
	static class PointClass { int x = 7; }
	static struct Data
	{
		Point point = Point(3);
		string[] list = ["a"];
		int[string] map;
	}
	static struct Essential { @essential int x; }
	
	foreach (strict; [false, true])
	{
		Json5Builder builder;
		builder.strict = strict;
		Data dst;
		dst.map = ["k": 1];
		assert(builder.deserialize(builder.parse("{point: null, list: null, map: null}"), dst));
		assert(dst.point.x == 3);
		assert(dst.list.length == 0);
		assert(dst.map == ["k": 1]);
		assert(deserializeForTest!PointClass("null", strict) is null);
		assert(deserializeForTest!(SumType!(int, string))("null", strict) == SumType!(int, string)(0));
		assert(deserializeForTest!(SumType!(int, string))("'a'", strict) == SumType!(int, string)("a"));
		assert(deserializeForTest!int("1.5", strict) == 1);
		assert(deserializeForTest!bool("1", strict));
		assertThrown!Exception(deserializeForTest!Essential("null", strict));
		// Tupleの余分な要素は無視する
		assert(deserializeForTest!(Tuple!(int, string))("[1, 'a', 2]", strict) == tuple(1, "a"));
		// インスタンスがあれば、クラスのメンバーに書き込む
		auto obj = new PointClass;
		assert(builder.deserialize(builder.parse("{x: 1}"), obj));
		assert(obj.x == 1);
	}
	// 空の文書も値がないものとして扱う
	assert(deserializeFromJsonString!Point("").x == 7);
	assert(deserializeFromJsonString!(string[])("").length == 0);
	
	// 必要な種類と実際の種類がメッセージから分かる
	assert(deserializeForTest!Point("1", true).collectExceptionMsg
		== "Cannot deserialize: object is required, but the value is integer");
	assert(deserializeForTest!int("'a'", true).collectExceptionMsg
		== "Cannot deserialize: integer or uinteger or floating is required, but the value is string");
}

// @kindのキーの値が文字列でない場合は、SumTypeの判別に使用しない
@safe unittest
{
	@kind("a") static struct KindA { int a; }
	static struct KindB { SumType!(KindA, int[string]) m; }
	
	auto dat = deserializeFromJsonString!KindB(`{m: {"$type": 1}}`);
	assert(dat.m.match!((int[string] v) => v == ["$type": 1], _ => false));
}

// SumTypeは、@kindのキーの位置によらず、@kindの値に対応する型として復元する
@safe unittest
{
	@kind("k1") static struct K1 { int a; }
	@kind("k2") static struct K2 { int b; }
	@kind("type", "k3") static struct K3 { int c; }
	alias ST = SumType!(int, K1, K2, K3);
	
	foreach (strict; [false, true])
	{
		assert(deserializeForTest!ST(`{"$type": "k1", a: 3}`, strict) == ST(K1(3)));
		assert(deserializeForTest!ST(`{"$type": "k2", b: 3}`, strict) == ST(K2(3)));
		assert(deserializeForTest!ST(`{b: 3, "$type": "k2"}`, strict) == ST(K2(3)));
		assert(deserializeForTest!ST(`{x: 0, y: 0, z: 0, "$type": "k1", a: 3}`, strict) == ST(K1(3)));
		assert(deserializeForTest!ST(`{"type": "k3", c: 3}`, strict) == ST(K3(3)));
	}
	foreach (src; [ST(1), ST(K1(1)), ST(K2(2)), ST(K3(3))])
		assert(deserializeFromJsonString!ST(serializeToJsonString(src)) == src);
}

// nullの参照とポインタは、変換メソッドの有無によらずnullとして出力する
@safe unittest
{
	static interface Shape { }
	static class PointClass { int x = 7; }
	static class ConvClass
	{
		int x;
		Json5Value toJson(ref Json5Builder b) const @safe { return b.make(x); }
		static ConvClass fromJson(in Json5Value) @safe { return new ConvClass; }
	}
	@kind("k") static class KindClass { int x; }
	static struct Node { int v; Node* next; }
	static struct Data
	{
		PointClass c;
		Shape i;
		ConvClass conv;
		int* p;
		Node* n;
		@objectFormat(true, true)
		PointClass f;
		@objectFormat(true, true)
		PointClass[] fs;
		SumType!(KindClass, int) st;
	}
	
	Data src;
	src.fs = [null];
	auto v = serializeToJson(src);
	static foreach (name; ["c", "i", "conv", "p", "n", "f", "st"])
		assert(v.asObject[name].type == Json5Type.nullfied, name);
	assert(v.asObject["fs"].asArray.value[0].type == Json5Type.nullfied);
	assert(serializeToJson(PointClass.init).type == Json5Type.nullfied);
	assert(serializeToJson(Data.init.p).type == Json5Type.nullfied);
}

// ポインタは、参照先の値を読み書きする
@safe unittest
{
	static class PointClass { int x = 7; }
	static struct Node { int v; Node* next; }
	static struct Data { PointClass c; int* p; Node* n; }
	
	static assert(isSerializable!Data);
	static assert(isSerializable!Node);
	static assert(isSerializable!(int*));
	static assert(!isSerializable!(void*));
	static assert(!isSerializable!(void function()));
	
	auto src = Data(new PointClass, new int(1), new Node(2, new Node(3)));
	src.c.x = 4;
	immutable str = serializeToJsonString(src);
	foreach (strict; [false, true])
	{
		Json5Builder builder;
		builder.strict = strict;
		// 割り当て済みのインスタンスへ、参照を変えずに読み込む
		auto dst = Data(new PointClass, new int, new Node(0, new Node));
		auto org = dst;
		assert(builder.deserialize(builder.parse(str), dst));
		assert(dst is org);
		assert(dst.c.x == 4);
		assert(*dst.p == 1);
		assert(dst.n.v == 2);
		assert(dst.n.next.v == 3);
		assert(dst.n.next.next is null);
		
		// 入力がnullの場合は、参照も参照先も変更しない
		assert(builder.deserialize(builder.parse(serializeToJsonString(Data.init)), dst));
		assert(dst is org);
		assert(dst.c.x == 4);
		assert(*dst.p == 1);
		
		// 入力と変換先の両方がnullの場合は、失敗としない
		dst = Data.init;
		assert(builder.deserialize(builder.parse(serializeToJsonString(Data.init)), dst));
		assert(dst is Data.init);
	}
}

// インスタンスは生成しないため、変換先がnullの場合は、既定ではnullのままとし、strictでは失敗とする
@safe unittest
{
	import std.exception: assertThrown;
	static class PointClass { int x = 7; }
	static struct Data(T) { T m; }
	
	void check(T)(T src)
	{
		Json5Builder builder;
		auto v = builder.serialize(Data!T(src));
		Data!T dst;
		assert(builder.deserialize(v, dst));
		assert(dst.m is null);
		assert(builder.deserialize!(Data!T)(v).m is null);
		builder.strict = true;
		assert(!builder.deserialize(v, dst));
		assert(dst.m is null);
		assertThrown!Exception(builder.deserialize!(Data!T)(v));
	}
	check(new PointClass);
	check(new int(1));
	
	// 書き換えられない参照先は変更しない
	Json5Builder builder;
	auto dst = Data!(const(int)*)(new int(1));
	assert(builder.deserialize(builder.serialize(Data!(const(int)*)(new int(2))), dst));
	assert(*dst.m == 1);
}

// 変換関数を使えば、インスタンスを割り当てていないポインタにも読み込める
@safe unittest
{
	static struct Proxy
	{
		static string to(in int* v) @safe { return v is null ? "" : (*v).to!string; }
		static int* from(string v) @safe { return v.length ? new int(v.to!int) : null; }
	}
	static struct Data { @(attr.convBy!Proxy) int* p; }
	
	auto dst = deserializeFromJson!Data(serializeToJson(Data(new int(5))));
	assert(*dst.p == 5);
	assert(deserializeFromJson!Data(serializeToJson(Data.init)).p is null);
}

// updateでも、nullの参照はnullとし、ポインタは参照先の値で更新する
@safe unittest
{
	static class PointClass { int x = 7; }
	
	Json5Builder builder;
	auto v = builder.parse("1");
	PointClass c;
	builder.update(v, c);
	assert(v.type == Json5Type.nullfied);
	int* p;
	builder.update(v, p);
	assert(v.type == Json5Type.nullfied);
	builder.update(v, new int(3));
	assert(v.get!int == 3);
}

// ASCII以外の空白は、位置とstrictの有無によらず、U+0020と同じように読み飛ばす
@safe unittest
{
	import std.array: appender, replace;
	import std.exception: assertThrown, collectExceptionMsg;
	import std.algorithm: canFind;
	
	static string roundTrip(string src, bool strict) @safe
	{
		Json5Builder builder;
		builder.strict = strict;
		auto dst = appender!string;
		builder.toPrettyString(dst, builder.parse(src));
		return dst.data;
	}
	
	immutable spaces = ["\t", "\v", "\f", "\u00A0", "\u1680",
		"\u2000", "\u2001", "\u2002", "\u2003", "\u2004", "\u2005", "\u2006", "\u2007", "\u2008", "\u2009", "\u200A",
		"\u2028", "\u2029", "\u202F", "\u205F", "\u3000", "\uFEFF"];
	// `_` を空白に置き換える
	immutable sources = [
		"_1_", "__'a'__", "_[_]_", "_{_}_", "_[_1_,_'a'_,_[_]_,_{_}_,_null_,_]_",
		"_{_a_:_1_,_'b'_:_'x'_,_\"c\"_:_true_,_d_:_[_1_]_,_}_",
		"_1_// c", "_1_/* c */_", "_/* c */_1", "_[_1_/* c */_]", "_[_1_,_// c\n_2_]", "_[_/* c */_1_]",
		"_{_a_:_1_/* c */_}", "_{_a_/* c */_:_/* d */_1_}", "_{_a_:_1_,_// c\n_b_:_2_}", "_[_1_\n_,_2_\r\n_]_\n_"];
	foreach (strict; [false, true])
	{
		assert(roundTrip("[1,\u30002]", strict) == roundTrip("[1,2]", strict));
		foreach (src; sources)
		{
			immutable expected = roundTrip(src.replace("_", " "), strict);
			foreach (ws; spaces)
				assert(roundTrip(src.replace("_", ws), strict) == expected, src);
		}
		// 空白ではない文字と、不正なUTF-8
		foreach (ws; ["\u0085", "\u180E", "\u200B", "\xA0", "\xE3\x80", "\xFF"])
		{
			assertThrown!Exception(roundTrip("[" ~ ws ~ "1]", strict));
			assertThrown!Exception(roundTrip("{a:" ~ ws ~ "1}", strict));
		}
		// 文字列の中では、値の一部として残す
		foreach (ws; spaces)
			assert(deserializeForTest!string("'" ~ ws ~ "a" ~ ws ~ "'", strict) == ws ~ "a" ~ ws);
		// 列はバイト数だけ進み、U+2028は行として数えない
		assert(roundTrip("[1\u3000\u2028x", strict).collectExceptionMsg.canFind("(line = 1, column = 9)"));
	}
}

// キーは、引用符の種類や書式によらず、読み直すと元に戻る形で出力する
@safe unittest
{
	import std.array: appender;
	
	static string toText(Json5Value v, Json5Options options = Json5Options.none) @safe
	{
		Json5Builder builder;
		auto dst = appender!string;
		builder.toPrettyString(dst, v, "", "", options);
		return dst.data;
	}
	
	immutable keys = ["", "a", "a b", "a-b", "1a", "a\"b", "a'b", "a\\b", "a\\nb", "a\nb", "a\r\nb", "\b\f\t\v",
		"\0", "\0a", "\x001", "a\": 0, \"c", "a: 0, c", "\u3042", "a\u3000b", "\u2028", "\uFEFF"];
	foreach (string key; keys)
	foreach (style; [QuotedStyle.doubleQuoted, QuotedStyle.singleQuoted, QuotedStyle.unquoted])
	foreach (singleLine; [false, true])
	{
		auto v = serializeToJson([key: 1]);
		v.asObject.singleLine = singleLine;
		foreach (ref kv; v.asObject.value.byKeyValue)
			kv.key.quotedStyle = style;
		immutable text = toText(v);
		// 引用符のないキーは、ASCII以外の文字の読み込みに対応していない
		if (style == QuotedStyle.unquoted && key == "\u3042")
		{
			assert(text.canFind("\u3042: 1"), text);
			continue;
		}
		assert(deserializeForTest!(int[string])(text, false) == [key: 1], text);
		// 数字で始まる引用符のないキーは、strictでは読めない
		if (style != QuotedStyle.unquoted || key != "1a")
			assert(deserializeForTest!(int[string])(text, true) == [key: 1], text);
	}
	
	// 変更の必要がないキーは、指定された書式のまま出力する
	Json5Builder builder;
	immutable src = `{a: 1,"b": 2,'c"d': 3,$_1: 4}`;
	assert(toText(builder.parse("{a: 1, \"b\": 2, 'c\"d': 3, $_1: 4\n}")) == src);
	// 文字列の値に対するオプションは、キーには適用しない
	assert(toText(builder.parse("{'\u3042/': 1\n}"), Json5Options.escapeNonAscii | Json5Options.escapeSlash)
		== "{'\u3042/': 1}");
	// NULの直後に数字が続く文字列の値も、strictで読み直せる
	assert(deserializeForTest!string(serializeToJsonString("\x001"), true) == "\x001");
}

/*******************************************************************************
 * ログ取得のためのユーティリティモジュール
 */
module voile.log;


import std.range: isInputRange, isOutputRange, isForwardRange, hasLength, hasSlicing;
import std.logger: Logger, FileLogger, MultiLogger, sharedLog, LogLevel, CreateFolder;



/*******************************************************************************
 * 
 */
struct LogData
{
	import std.datetime, std.json;
	import voile.json;
	///
	ulong    id;
	///
	LogLevel level;
	///
	SysTime  time;
	///
	string   file;
	///
	uint     line;
	///
	string   msg;
	///
	string   moduleName;
	///
	string   funcName;
	///
	string   prettyFuncName;
	///
	string   threadId;
	
	///
	JSONValue json() @safe nothrow const @property
	{
		JSONValue ret;
		ret.setValue("id", id);
		ret.setValue("level", level);
		ret.setValue("time", time.toISOExtString);
		ret.setValue("file", file);
		ret.setValue("line", line);
		ret.setValue("msg", msg);
		ret.setValue("moduleName", moduleName);
		ret.setValue("funcName", funcName);
		ret.setValue("prettyFuncName", prettyFuncName);
		ret.setValue("threadId", threadId);
		return ret;
	}
	///
	void json(JSONValue v) @safe nothrow @property
	{
		try
		{
			id             = v.getValue("id", id.init);
			level          = v.getValue("level", level.init);
			time           = SysTime.fromISOExtString(v.getValue("time", string.init));
			file           = v.getValue("file", file.init);
			line           = v.getValue("line", line.init);
			msg            = v.getValue("msg", msg.init);
			moduleName     = v.getValue("moduleName", moduleName.init);
			funcName       = v.getValue("funcName", funcName.init);
			prettyFuncName = v.getValue("prettyFuncName", prettyFuncName.init);
			threadId       = v.getValue("threadId", threadId.init);
		}
		catch (Exception e)
		{
			/* DO NOTHING */
		}
	}
	
	///
	string toString() const
	{
		return json.toString();
	}
}

@safe unittest
{
	import std.datetime, std.concurrency, core.thread, std.logger;
	LogData logData1;
	with (logData1)
	{
		id         = 0;
		level      = LogLevel.warning;
		time       = Clock.currTime();
		file       = __FILE__;
		line       = __LINE__;
		moduleName = __MODULE__;
		funcName   = __FUNCTION__;
		threadId   = "Thread";
		msg        = "message";
	}
	LogData logData2;
	logData2.json = logData1.json;
	
	assert(logData2.id == logData1.id);
	assert(logData2.level == logData1.level);
	assert(logData2.time == logData1.time);
	assert(logData2.file == logData1.file);
	assert(logData2.line == logData1.line);
	assert(logData2.moduleName == logData1.moduleName);
	assert(logData2.funcName == logData1.funcName);
	assert(logData2.threadId == logData1.threadId);
	assert(logData2.msg == logData1.msg);
}


/*******************************************************************************
 * 
 */
interface LogStorageInput
{
	///
	LogData front() const @property;
	///
	bool empty() const @property;
	///
	void popFront();
	///
	void reset();
}

/*******************************************************************************
 * 
 */
interface LogStorageOutput
{
	import std.datetime;
	///
	void put(LogData datas);
	///
	void clear();
}
static assert(isInputRange!(LogStorageInput));
static assert(isOutputRange!(LogStorageOutput, LogData));





/*******************************************************************************
 * 
 */
class LogStorageInMemory: LogStorageInput, LogStorageOutput
{
private:
	const(LogData)[] _datas;
	size_t _idx;
public:
	///
	LogData front() @safe const @property
	{
		return _datas[_idx];
	}
	
	///
	bool empty() @safe const @property
	{
		return _idx == _datas.length;
	}
	
	///
	void popFront() @safe
	{
		_idx++;
	}
	
	///
	void put(LogData data) @safe
	{
		_datas ~= data;
	}
	
	///
	void reset() pure nothrow @safe @nogc
	{
		_idx = 0;
	}
	///
	void clear() pure nothrow @safe @nogc
	{
		_idx = 0;
		_datas = null;
	}
	
	///
	LogStorageInMemory save() pure nothrow @safe const
	{
		auto ls = new LogStorageInMemory;
		ls._idx   = _idx;
		ls._datas = _datas;
		return ls;
	}
	
	///
	size_t currentIndex() pure nothrow @nogc @safe const @property
	{
		return _idx;
	}
	
	///
	size_t length() pure nothrow @nogc @safe const @property
	{
		return _datas.length;
	}
	
	/// 
	LogStorageInMemory opSlice() pure nothrow @safe const
	{
		return save();
	}
	
	/// ditto
	LogStorageInMemory opSlice(size_t begin, size_t end) pure nothrow @safe const
	{
		auto ls = new LogStorageInMemory;
		ls._idx   = 0;
		ls._datas = _datas[begin..end];
		return ls;
	}
	
	/// 
	auto slice() pure nothrow @safe const
	{
		return _datas[];
	}
	
	/// ditto
	auto slice(size_t begin, size_t end) pure nothrow @safe const
	{
		return _datas[begin..end];
	}
	
	///
	alias opDoller = length;
}

static assert(isForwardRange!LogStorageInMemory);
static assert(hasLength!LogStorageInMemory);
static assert(hasSlicing!LogStorageInMemory);
static assert(hasLength!(typeof(LogStorageInMemory.slice())));
static assert(hasSlicing!(typeof(LogStorageInMemory.slice())));
static assert(hasLength!(typeof(LogStorageInMemory.slice(0,0))));
static assert(hasSlicing!(typeof(LogStorageInMemory.slice(0,0))));


/*******************************************************************************
 * 
 */
class LogStorageLogger : Logger
{
private:
	size_t _currentId;
	LogStorageOutput _logDst;
public:
	
	///
	this(LogStorageOutput logDst, LogLevel lv = LogLevel.all) @safe
	{
		_logDst = logDst;
		_currentId = 0;
		super(lv);
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.conv, core.thread, std.range;
		LogData log;
		log.id         = _currentId++;
		log.level      = payload.logLevel;
		log.time       = payload.timestamp;
		log.msg        = payload.msg;
		log.file       = payload.file;
		log.line       = payload.line;
		log.moduleName = payload.moduleName;
		log.funcName   = payload.funcName;	
		log.threadId   = text(payload.threadId);
		put(_logDst, log);
	}
}


/*******************************************************************************
 * メモリ内のロガー
 */
class InMemoryLogger: LogStorageLogger
{
private:
	LogStorageInMemory _logStorage;
	
	
public:
	
	///
	this(LogLevel lv = LogLevel.all) @safe
	{
		_logStorage = new LogStorageInMemory;
		super(_logStorage, lv);
	}
	
	///
	inout(LogStorageInMemory) logStorage() pure nothrow @safe inout @property
	{
		return _logStorage;
	}
	
	/// 
	auto slice() pure nothrow @safe const
	{
		return _logStorage.slice;
	}
	
	/// ditto
	auto slice(size_t begin, size_t end) pure nothrow @safe const
	{
		return _logStorage.slice(begin, end);
	}
	
}

///
@system unittest
{
	auto logger = new InMemoryLogger(LogLevel.info);
	logger.trace("TRACETEST"); // ignore
	logger.info("INFOTEST");
	logger.warning("WARNINGTEST");
	logger.error("ERRORTEST");
	auto input = logger.logStorage;
	assert(!input.empty);
	assert(input.front.id == 0);
	assert(input.front.msg == "INFOTEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 1);
	assert(input.front.msg == "WARNINGTEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 2);
	assert(input.front.msg == "ERRORTEST");
	input.popFront();
	assert(input.empty);
}


/*******************************************************************************
 * テキストファイルのロガー
 * 
 * `autoflush` が `true` の場合は、1件記録するごとにファイルへ書き出す。
 * 無効にするのは、記録先がネットワークドライブや、書き込みキャッシュを無効にした
 * 外付けドライブの場合だけにすること。1件ごとの書き出しが負荷になることがある。
 * 無効にすると、異常終了したときに、書き出していない記録が失われる。
 * 
 * ファイル名を渡した場合の改行は `\n` である。`File` を渡した場合は、開いたときの
 * モードに従い、Windows のテキストモードでは `\r\n` になる。
 */
class TextFileLogger: FileLogger
{
	import std.concurrency: Tid;
	import std.datetime: SysTime;
	import std.stdio: File;
private:
	bool _autoflush;
public:
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      fn                   = 記録するファイルの名前
	 *      lv                   = ログレベル
	 *      createFileNameFolder = ファイルを置くフォルダーを作るかどうか
	 *      file                 = 記録するファイル
	 *      autoflush            = 1件記録するごとに書き出すかどうか
	 */
	this(in string fn, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		this(fn, lv, CreateFolder.yes, autoflush);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		bool autoflush = true) @safe
	{
		super(fn, lv, createFileNameFolder);
		// 基底クラスはテキストモードで開くため、OSによらず改行が\nになるように開き直す
		file_.open(fn, "ab");
		_autoflush = autoflush;
	}
	/// ditto
	this(File file, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		super(file, lv);
		_autoflush = autoflush;
	}
	///
	override protected void beginLogMsg(string file, int line, string funcName,
		string prettyFuncName, string moduleName, LogLevel logLevel,
		Tid threadId, SysTime timestamp, Logger logger)
		@safe
	{
		import std.logger: systimeToISOString;
		import std.string : lastIndexOf;
		import std.format: formattedWrite;
		//ptrdiff_t fnIdx = file.lastIndexOf('/') + 1;
		//ptrdiff_t funIdx = funcName.lastIndexOf('.') + 1;
		auto writer = this.file.lockingTextWriter();
		writer.systimeToISOString(timestamp);
		writer.formattedWrite(" [%s] %s(%s) %s: ", logLevel, file, line, funcName);
	}
	
	///
	override protected void logMsgPart(scope const(char)[] msg)
	{
		import std.format: formattedWrite;
		formattedWrite(this.file.lockingTextWriter(), "%s", msg);
	}
	
	///
	override protected void finishLogMsg()
	{
		this.file.lockingTextWriter().put("\n");
		if (_autoflush)
			flush();
	}
	
	/***************************************************************************
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	void flush() @safe
	{
		this.file.flush();
	}
}

/*******************************************************************************
 * 末尾に終端があるファイルへ、終端の前に追記する
 * 
 * 記録をためておき、終端と一緒にまとめて書く。書き出しと書き出しの間はファイルに
 * 触れないため、その間に異常終了しても、終端が揃ったファイルが残る。
 */
private struct FooterFileWriter
{
private:
	import std.stdio: File;
	
	enum size_t bufferSize = 4096;
	
	File _file;
	string _footer;
	bool _autoflush;
	// 終端を書き始める位置。改行のバイト数はファイルの開き方で変わるため、位置で覚える
	long _pos;
	char _last;
	// GCによる破棄の途中でも読めるように、GC管理外のメモリを使用する。
	// std.container.Arrayはデストラクタが@systemで、ロガーの派生クラスを@safeにできなくなる
	char* _ptr;
	size_t _length;
	size_t _capacity;
public:
	@disable this(this);
	
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      file      = 読み書きと位置の移動ができるファイル
	 *      initial   = ファイルが空の場合に書く雛形
	 *      tag       = 既存のファイルの末尾から探す、終端の目印
	 *      footer    = 記録の後に書く終端
	 *      autoflush = 1件ごとに書き出すかどうか
	 */
	this(File file, string initial, string tag, string footer, bool autoflush)
	{
		import std.algorithm: endsWith, min, stripRight;
		import std.ascii: isWhite;
		import std.exception: enforce;
		import std.stdio: SEEK_END;
		import std.string: representation;
		_file = file;
		_footer = footer;
		_autoflush = autoflush;
		if (_file.size == 0)
		{
			_file.lockingTextWriter().put(initial);
			_file.flush();
		}
		ubyte[64] buf;
		const size = _file.size;
		const len = cast(size_t)min(size, buf.length);
		_file.seek(-cast(long)len, SEEK_END);
		auto tail = _file.rawRead(buf[0 .. len]).stripRight!(c => c.isWhite);
		enforce(tail.endsWith(tag.representation), "The log file does not end with `" ~ tag ~ "`.");
		const trimmed = tail[0 .. $ - tag.length].stripRight!(c => c.isWhite);
		enforce(trimmed.length > 0, "The log file has no content before `" ~ tag ~ "`.");
		_pos = size - len + trimmed.length;
		_last = trimmed[$ - 1];
	}
	
	///
	~this() @trusted
	{
		import core.memory: pureFree;
		pureFree(_ptr);
		_ptr = null;
	}
	
	/// 最後の記録(ない場合は雛形)が、指定した文字で終わるかどうか
	bool endsWith(char c) const
	{
		return _last == c;
	}
	
	/// 書き出していない記録がないかどうか
	bool empty() const
	{
		return _length == 0;
	}
	
	/// 書き出す時期かどうか
	bool needsFlush() const
	{
		return _autoflush || _length >= bufferSize;
	}
	
	/// 記録をためる
	void put(scope const(char)[] str)
	{
		import core.exception: onOutOfMemoryError;
		import core.memory: pureRealloc;
		import std.algorithm: max;
		if (str.length == 0)
			return;
		const required = _length + str.length;
		if (required > _capacity)
		{
			const newCapacity = max(required, _capacity * 2, bufferSize);
			auto newPtr = cast(char*)pureRealloc(_ptr, newCapacity);
			if (newPtr is null)
				onOutOfMemoryError();
			_ptr = newPtr;
			_capacity = newCapacity;
		}
		_ptr[_length .. required] = str[];
		_length = required;
		_last = str[$ - 1];
	}
	
	/// ためた記録と終端を、ファイルへ書き出す
	void flush()
	{
		if (empty)
			return;
		_file.seek(_pos);
		_file.lockingTextWriter().put(_ptr[0 .. _length]);
		const pos = _file.tell;
		_file.lockingTextWriter().put(_footer);
		_file.flush();
		// 失敗した場合に同じ位置から書き直せるように、成功してから進める
		_pos = pos;
		_length = 0;
	}
}

/*******************************************************************************
 * JSONファイルのロガー
 * 
 * `autoflush` が `true` の場合は、1件記録するごとにファイルへ書き出す。
 * 無効にするのは、記録先がネットワークドライブや、書き込みキャッシュを無効にした
 * 外付けドライブの場合だけにすること。1件ごとの書き出しが負荷になることがある。
 * 無効にすると、異常終了したときに、書き出していない記録が失われる。
 * 
 * ファイル名を渡した場合の改行は `\n` である。`File` を渡した場合は、開いたときの
 * モードに従い、Windows のテキストモードでは `\r\n` になる。
 * 
 * 渡す `File` は、読み書きと位置の移動ができるように、新規なら `"w+b"`、既存のファイルなら
 * `"r+b"` などで開く。空のファイルには雛形を書き、既存のファイルには末尾の `]` の前に追記する。
 * 既存のファイルの末尾に `]` がない場合は、内容を壊さないように例外を投げる。
 */
class JsonFileLogger: Logger
{
private:
	import std.concurrency: Tid;
	import std.datetime: SysTime;
	import std.stdio: File;
	File _file;
	FooterFileWriter _writer;
	string _filename;
	
	void writeOut() @trusted
	{
		import std.stdio: LockType;
		if (_writer.empty)
			return;
		_file.lock(LockType.readWrite);
		scope (exit)
			_file.unlock();
		_writer.flush();
	}
public:
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      fn                   = 記録するファイルの名前
	 *      lv                   = ログレベル
	 *      createFileNameFolder = ファイルを置くフォルダーを作るかどうか
	 *      file                 = 記録するファイル
	 *      autoflush            = 1件記録するごとに書き出すかどうか
	 */
	this(in string fn, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		this(fn, lv, CreateFolder.yes, autoflush);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		bool autoflush = true) @trusted
	{

		import std.file : exists, mkdirRecurse;
		import std.path : dirName;
		import std.conv : text;
		import core.stdc.stdio;
		super(lv);
		_filename = fn;
		if (createFileNameFolder)
		{
			auto d = dirName(_filename);
			mkdirRecurse(d);
			assert(exists(d), text("The folder the FileLogger should have",
			                       " created in '", d,"' could not be created."));
		}
		_file.open(_filename, _filename.exists ? "r+b": "w+b");
		_writer = FooterFileWriter(_file, "[]\n", "]", "\n]\n", autoflush);
	}
	/// ditto
	this(File file, const LogLevel lv = LogLevel.all, bool autoflush = true) @trusted
	{
		super(lv);
		_file = file;
		_writer = FooterFileWriter(_file, "[]\n", "]", "\n]\n", autoflush);
	}
	
	/***************************************************************************
	 * デストラクタ
	 * 
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	~this() @trusted
	{
		// GCによる破棄の途中では例外を生成できないため、書き出せない場合は事前に除く
		if (!_file.isOpen)
			return;
		try
			writeOut();
		catch (Exception)
		{
			// 破棄を続ける
		}
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.format: formattedWrite;
		import std.json: JSONValue;
		synchronized (this)
		{
			_writer.put(_writer.endsWith('[') ? "\n" : ",\n");
			_writer.formattedWrite(
				"{"
				~`"file":%s,`
				~`"line":"%s",`
				~`"funcName":"%s",`
				~`"prettyFuncName":%s,`
				~`"moduleName":"%s",`
				~`"logLevel":"%s",`
				~`"threadId":"%s",`
				~`"time":"%s",`
				~`"msg":%s`
				~`}`,
				JSONValue(payload.file).toString,
				payload.line,
				payload.funcName,
				JSONValue(payload.prettyFuncName).toString,
				payload.moduleName,
				payload.logLevel,
				payload.threadId,
				payload.timestamp.toISOExtString(),
				JSONValue(payload.msg).toString
			);
			if (_writer.needsFlush)
				writeOut();
		}
	}
	
	/***************************************************************************
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	void flush() @trusted
	{
		synchronized (this)
			writeOut();
	}
	
	///
	string getFilename()
	{
		return _filename;
	}
	
	///
	static LogStorageInput loadFromFile(string fileName)
	{
		return new class LogStorageInput
		{
			import std.stdio;
			File file;
			typeof(file.byLine()) byLine;
			const(char)[] line;
			ulong id;
			
			this()
			{
				file.open(fileName, "r");
				reset();
			}
			///
			LogData front() const @property
			{
				import voile.json;
				LogData ret;
				ret.deserializeFromJsonString(cast(string)line);
				ret.id = id;
				return ret;
			}
			///
			bool empty() const @property
			{
				return line == "]";
			}
			///
			void popFront()
			{
				import std.string;
				byLine.popFront();
				line = byLine.front.chomp(",");
				id++;
			}
			///
			void reset()
			{
				file.seek(0);
				byLine = file.byLine();
				popFront();
				id = 0;
			}
		};
	}
}

@system unittest
{
	import voile.fs;
	auto fs = createDisposableDir("ut");
	auto logger = new JsonFileLogger(fs.absolutePath("jsonlogger.json"));
	logger.trace("TRACETEST");
	logger.info("INFOTEST");
	logger.warning("WARNINGTEST");
	logger.error("ERRORTEST");
	logger.destroy();
	auto input = JsonFileLogger.loadFromFile(fs.absolutePath("jsonlogger.json"));
	assert(!input.empty);
	assert(input.front.id == 0);
	assert(input.front.msg == "TRACETEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 1);
	assert(input.front.msg == "INFOTEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 2);
	assert(input.front.msg == "WARNINGTEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 3);
	assert(input.front.msg == "ERRORTEST");
	input.popFront();
	assert(input.empty);
	input.destroy();
}

/*******************************************************************************
 * JSONファイルのロガー
 * 
 * `autoflush` が `true` の場合は、1件記録するごとにファイルへ書き出す。
 * 無効にするのは、記録先がネットワークドライブや、書き込みキャッシュを無効にした
 * 外付けドライブの場合だけにすること。1件ごとの書き出しが負荷になることがある。
 * 無効にすると、異常終了したときに、書き出していない記録が失われる。
 * 
 * ファイル名を渡した場合の改行は `\n` である。`File` を渡した場合は、開いたときの
 * モードに従い、Windows のテキストモードでは `\r\n` になる。
 */
class JsonLineFileLogger: Logger
{
private:
	import std.concurrency: Tid;
	import std.datetime: SysTime;
	import std.stdio: File;
	File _file;
	string _filename;
	bool _autoflush;
public:
	
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      fn                   = 記録するファイルの名前
	 *      lv                   = ログレベル
	 *      createFileNameFolder = ファイルを置くフォルダーを作るかどうか
	 *      file                 = 記録するファイル
	 *      autoflush            = 1件記録するごとに書き出すかどうか
	 */
	this(in string fn, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		this(fn, lv, CreateFolder.yes, autoflush);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		bool autoflush = true) @safe
	{
		import std.file : exists, mkdirRecurse;
		import std.path : dirName;
		import std.conv : text;
		import core.stdc.stdio;
		super(lv);
		_filename = fn;
		_autoflush = autoflush;
		if (createFileNameFolder)
		{
			auto d = dirName(_filename);
			mkdirRecurse(d);
			assert(exists(d), text("The folder the FileLogger should have",
			                       " created in '", d,"' could not be created."));
		}
		_file.open(_filename, "ab");
	}
	/// ditto
	this(File file, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		super(lv);
		_file = file;
		_autoflush = autoflush;
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.format: formattedWrite;
		import std.json: JSONValue;
		import core.stdc.stdio;
		import std.stdio;
		auto writer = _file.lockingTextWriter();
		writer.formattedWrite(
			"{"
			~`"file":%s,`
			~`"line":"%s",`
			~`"funcName":"%s",`
			~`"prettyFuncName":%s,`
			~`"moduleName":"%s",`
			~`"logLevel":"%s",`
			~`"threadId":"%s",`
			~`"time":"%s",`
			~`"msg":%s`
			~`}`~"\n",
			JSONValue(payload.file).toString,
			payload.line,
			payload.funcName,
			JSONValue(payload.prettyFuncName).toString,
			payload.moduleName,
			payload.logLevel,
			payload.threadId,
			payload.timestamp.toISOExtString(),
			JSONValue(payload.msg).toString
		);
		if (_autoflush)
			flush();
	}
	
	/***************************************************************************
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	void flush() @safe
	{
		_file.flush();
	}
	
	///
	string getFilename() const pure nothrow @safe
	{
		return _filename;
	}
	
	///
	static LogStorageInput loadFromFile(string fileName)
	{
		return new class LogStorageInput
		{
			import std.stdio;
			File file;
			typeof(file.byLine()) byLine;
			const(char)[] line;
			ulong id;
			
			this()
			{
				file.open(fileName, "r");
				reset();
			}
			///
			LogData front() const @property
			{
				import voile.json;
				LogData ret;
				ret.deserializeFromJsonString(cast(string)line);
				ret.id = id;
				return ret;
			}
			///
			bool empty() const @property
			{
				return line.length == 0;
			}
			///
			void popFront()
			{
				byLine.popFront();
				line = byLine.front;
				id++;
			}
			///
			void reset()
			{
				file.seek(0);
				byLine = file.byLine();
				line = byLine.front;
				id = 0;
			}
		};
	}
}

@system unittest
{
	import voile.fs;
	auto fs = createDisposableDir("ut");
	auto logger = new JsonLineFileLogger(fs.absolutePath("jsonlinelogger.jsonl"), autoflush: true);
	logger.trace("TRACETEST");
	logger.info("INFOTEST");
	logger.warning("WARNINGTEST");
	logger.error("ERRORTEST");
	logger.destroy();
	auto input = JsonLineFileLogger.loadFromFile(fs.absolutePath("jsonlinelogger.jsonl"));
	assert(!input.empty);
	assert(input.front.id == 0);
	assert(input.front.msg == "TRACETEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 1);
	assert(input.front.msg == "INFOTEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 2);
	assert(input.front.msg == "WARNINGTEST");
	input.popFront();
	assert(!input.empty);
	assert(input.front.id == 3);
	assert(input.front.msg == "ERRORTEST");
	input.popFront();
	assert(input.empty);
	input.destroy();
}

/*******************************************************************************
 * XMLファイルのロガー
 * 
 * `autoflush` が `true` の場合は、1件記録するごとにファイルへ書き出す。
 * 無効にするのは、記録先がネットワークドライブや、書き込みキャッシュを無効にした
 * 外付けドライブの場合だけにすること。1件ごとの書き出しが負荷になることがある。
 * 無効にすると、異常終了したときに、書き出していない記録が失われる。
 * 
 * ファイル名を渡した場合の改行は `\n` である。`File` を渡した場合は、開いたときの
 * モードに従い、Windows のテキストモードでは `\r\n` になる。
 * 
 * 渡す `File` は、読み書きと位置の移動ができるように、新規なら `"w+b"`、既存のファイルなら
 * `"r+b"` などで開く。空のファイルには雛形を書き、既存のファイルには末尾の `</Log>` の前に追記する。
 * 既存のファイルの末尾に `</Log>` がない場合は、内容を壊さないように例外を投げる。
 */
class XmlFileLogger: Logger
{
private:
	import std.concurrency: Tid;
	import std.datetime: SysTime;
	import std.stdio: File;
	File _file;
	FooterFileWriter _writer;
	string _filename;
	
	enum string _initial = "<?xml version=\"1.0\" encoding=\"UTF-8\" ?>\n<Log>\n</Log>\n";
	
	void writeOut() @trusted
	{
		_writer.flush();
	}
public:
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      fn                   = 記録するファイルの名前
	 *      lv                   = ログレベル
	 *      createFileNameFolder = ファイルを置くフォルダーを作るかどうか
	 *      file                 = 記録するファイル
	 *      autoflush            = 1件記録するごとに書き出すかどうか
	 */
	this(in string fn, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		this(fn, lv, CreateFolder.yes, autoflush);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		bool autoflush = true) @trusted
	{

		import std.file : exists, mkdirRecurse;
		import std.path : dirName;
		import std.conv : text;
		import core.stdc.stdio;
		super(lv);
		_filename = fn;
		if (createFileNameFolder)
		{
			auto d = dirName(_filename);
			mkdirRecurse(d);
			assert(exists(d), text("The folder the FileLogger should have",
			                       " created in '", d,"' could not be created."));
		}
		_file.open(_filename, _filename.exists ? "r+b": "w+b");
		_writer = FooterFileWriter(_file, _initial, "</Log>", "\n</Log>\n", autoflush);
	}
	/// ditto
	this(File file, const LogLevel lv = LogLevel.all, bool autoflush = true) @trusted
	{
		super(lv);
		_file = file;
		_writer = FooterFileWriter(_file, _initial, "</Log>", "\n</Log>\n", autoflush);
	}
	
	/***************************************************************************
	 * デストラクタ
	 * 
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	~this() @trusted
	{
		// GCによる破棄の途中では例外を生成できないため、書き出せない場合は事前に除く
		if (!_file.isOpen)
			return;
		try
			writeOut();
		catch (Exception)
		{
			// 破棄を続ける
		}
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.format: formattedWrite;
		import std.json: JSONValue;
		string encode(string str)
		{
			import std.string: translate;
			return str.translate([
				'&': "&amp;",
				'"': "&quot;",
				'\'': "&apos;",
				'<': "&lt;",
				'>': "&gt;"]);
		}
		synchronized (this)
		{
			_writer.put("\n");
			_writer.formattedWrite(
				"<LogEntry"
				~` file="%s"`
				~` line="%s"`
				~` funcName="%s"`
				~` prettyFuncName="%s"`
				~` moduleName="%s"`
				~` logLevel="%s"`
				~` threadId="%s"`
				~` time="%s"`
				~` msg="%s"`
				~" />",
				encode(payload.file),
				payload.line,
				payload.funcName,
				encode(payload.prettyFuncName),
				payload.moduleName,
				payload.logLevel,
				payload.threadId,
				payload.timestamp.toISOExtString(),
				encode(payload.file)
			);
			if (_writer.needsFlush)
				writeOut();
		}
	}
	
	/***************************************************************************
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	void flush() @trusted
	{
		synchronized (this)
			writeOut();
	}
	
	///
	string getFilename()
	{
		return _filename;
	}
}


/*******************************************************************************
 * CSVファイルのロガー
 * 
 * `autoflush` が `true` の場合は、1件記録するごとにファイルへ書き出す。
 * 無効にするのは、記録先がネットワークドライブや、書き込みキャッシュを無効にした
 * 外付けドライブの場合だけにすること。1件ごとの書き出しが負荷になることがある。
 * 無効にすると、異常終了したときに、書き出していない記録が失われる。
 * 
 * ファイル名を渡した場合の改行は `\n` である。`File` を渡した場合は、開いたときの
 * モードに従い、Windows のテキストモードでは `\r\n` になる。
 */
class CsvFileLogger: Logger
{
private:
	import std.concurrency: Tid;
	import std.datetime: SysTime;
	import std.stdio: File;
	File _file;
	string _filename;
	bool _autoflush;
public:
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      fn                   = 記録するファイルの名前
	 *      lv                   = ログレベル
	 *      createFileNameFolder = ファイルを置くフォルダーを作るかどうか
	 *      file                 = 記録するファイル
	 *      autoflush            = 1件記録するごとに書き出すかどうか
	 */
	this(in string fn, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		this(fn, lv, CreateFolder.yes, autoflush);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		bool autoflush = true) @trusted
	{

		import std.file : exists, mkdirRecurse;
		import std.path : dirName;
		import std.conv : text;
		import core.stdc.stdio;
		super(lv);
		_filename = fn;
		_autoflush = autoflush;
		if (createFileNameFolder)
		{
			auto d = dirName(_filename);
			mkdirRecurse(d);
			assert(exists(d), text("The folder the FileLogger should have",
			                       " created in '", d,"' could not be created."));
		}
		_file.open(_filename, "a+b");
	}
	/// ditto
	this(File file, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		super(lv);
		_file = file;
		_autoflush = autoflush;
	}
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.format: formattedWrite;
		import std.json: JSONValue;
		import core.stdc.stdio;
		import std.stdio;
		// lockingBinaryWriterは、Windowsでは破棄のたびに書き出すため使用しない
		auto writer = _file.lockingTextWriter();
		writer.formattedWrite(
			 `%s,`
			~`%s,`
			~`%s,`
			~`%s,`
			~`%s,`
			~`%s,`
			~`%s,`
			~`%s,`
			~`%s`
			~"\n",
			JSONValue(payload.file).toString,
			payload.line,
			payload.funcName,
			JSONValue(payload.prettyFuncName).toString,
			payload.moduleName,
			payload.logLevel,
			payload.threadId,
			payload.timestamp.toISOExtString(),
			JSONValue(payload.msg).toString
		);
		if (_autoflush)
			flush();
	}
	
	/***************************************************************************
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	void flush() @safe
	{
		_file.flush();
	}
	
	///
	string getFilename()
	{
		return _filename;
	}
}

/*******************************************************************************
 * TSVファイルのロガー
 * 
 * `autoflush` が `true` の場合は、1件記録するごとにファイルへ書き出す。
 * 無効にするのは、記録先がネットワークドライブや、書き込みキャッシュを無効にした
 * 外付けドライブの場合だけにすること。1件ごとの書き出しが負荷になることがある。
 * 無効にすると、異常終了したときに、書き出していない記録が失われる。
 * 
 * ファイル名を渡した場合の改行は `\n` である。`File` を渡した場合は、開いたときの
 * モードに従い、Windows のテキストモードでは `\r\n` になる。
 */
class TsvFileLogger: Logger
{
private:
	import std.concurrency: Tid;
	import std.datetime: SysTime;
	import std.stdio: File;
	File _file;
	string _filename;
	bool _autoflush;
public:
	/***************************************************************************
	 * コンストラクタ
	 * 
	 * Params:
	 *      fn                   = 記録するファイルの名前
	 *      lv                   = ログレベル
	 *      createFileNameFolder = ファイルを置くフォルダーを作るかどうか
	 *      file                 = 記録するファイル
	 *      autoflush            = 1件記録するごとに書き出すかどうか
	 */
	this(in string fn, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		this(fn, lv, CreateFolder.yes, autoflush);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		bool autoflush = true) @trusted
	{

		import std.file : exists, mkdirRecurse;
		import std.path : dirName;
		import std.conv : text;
		import core.stdc.stdio;
		super(lv);
		_filename = fn;
		_autoflush = autoflush;
		if (createFileNameFolder)
		{
			auto d = dirName(_filename);
			mkdirRecurse(d);
			assert(exists(d), text("The folder the FileLogger should have",
			                       " created in '", d,"' could not be created."));
		}
		_file.open(_filename, "a+b");
	}
	/// ditto
	this(File file, const LogLevel lv = LogLevel.all, bool autoflush = true) @safe
	{
		super(lv);
		_file = file;
		_autoflush = autoflush;
	}
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.format: formattedWrite;
		import std.json: JSONValue;
		import core.stdc.stdio;
		import std.stdio;
		// lockingBinaryWriterは、Windowsでは破棄のたびに書き出すため使用しない
		auto writer = _file.lockingTextWriter();
		writer.formattedWrite(
			 "%s\t"
			~"%s\t"
			~"%s\t"
			~"\"%s\"\t"
			~"%s\t"
			~"%s\t"
			~"%s\t"
			~"%s\n",
			JSONValue(payload.file).toString,
			payload.line,
			payload.funcName,
			payload.prettyFuncName,
			payload.moduleName,
			payload.logLevel,
			payload.threadId,
			payload.timestamp.toISOExtString(),
			JSONValue(payload.msg).toString
		);
		if (_autoflush)
			flush();
	}
	
	/***************************************************************************
	 * 書き出していない記録を、ファイルへ書き出す
	 */
	void flush() @safe
	{
		_file.flush();
	}
	
	///
	string getFilename()
	{
		return _filename;
	}
}


// ファイルへ保存するロガーの、書き出しの時期と改行
@system unittest
{
	import std.algorithm: canFind;
	import std.file: getSize, readText;
	import std.meta: AliasSeq;
	import std.stdio: File;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	static foreach (L; AliasSeq!(TextFileLogger, JsonFileLogger, JsonLineFileLogger,
		XmlFileLogger, CsvFileLogger, TsvFileLogger))
	{{
		auto path = fs.absolutePath(L.stringof ~ "-default.log");
		auto logger = new L(path);
		const initSize = path.getSize;
		logger.info("テスト");
		const size1 = path.getSize;
		assert(size1 > initSize);
		logger.info("テスト");
		assert(path.getSize > size1);
		logger.destroy();
		assert(!path.readText.canFind('\r'));
		// XmlFileLoggerとTsvFileLoggerはメッセージを出力しない
		static if (!is(L == XmlFileLogger) && !is(L == TsvFileLogger))
			assert(path.readText.canFind("テスト"));
		
		path = fs.absolutePath(L.stringof ~ "-manual.log");
		logger = new L(path, autoflush: false);
		logger.info("test");
		assert(path.getSize == initSize);
		logger.flush();
		assert(path.getSize > initSize);
		const flushedSize = path.getSize;
		logger.info("test");
		assert(path.getSize == flushedSize);
		logger.destroy();
		assert(path.getSize > flushedSize);
		
		// 改行は、渡されたFileの開き方に従う
		foreach (mode; ["w+", "w+b"])
		{
			path = fs.absolutePath(L.stringof ~ "-file.log");
			logger = new L(File(path, mode));
			logger.info("test");
			logger.destroy();
			version (Windows)
				assert(path.readText.canFind("\r\n") == (mode == "w+"));
			else
				assert(!path.readText.canFind('\r'));
		}
	}}
}

// JsonFileLoggerとXmlFileLoggerは、どの時点でも正しい形式のファイルを残す
@system unittest
{
	import std.algorithm: count, endsWith;
	import std.array: replicate;
	import std.exception: assertThrown;
	import std.file: exists, readText, remove, write;
	import std.json: parseJSON;
	import std.meta: AliasSeq;
	import std.stdio: File;
	import std.string: strip;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	auto path = fs.absolutePath("test.log");
	static foreach (L; AliasSeq!(JsonFileLogger, XmlFileLogger))
	{{
		size_t countRecords()
		{
			auto text = path.readText;
			static if (is(L == JsonFileLogger))
			{
				return text.parseJSON.array.length;
			}
			else
			{
				assert(text.count("</Log>") == 1);
				assert(text.strip.endsWith("</Log>"));
				return text.count("<LogEntry ");
			}
		}
		foreach (suffix; ["", "b"]) foreach (autoflush; [true, false])
		{
			if (path.exists)
				path.remove();
			// 新規作成に続けて、既存のファイルへ追記する
			foreach (n, mode; ["w+", "r+"])
			{
				auto logger = new L(File(path, mode ~ suffix), autoflush: autoflush);
				foreach (i; 0 .. 3)
				{
					logger.info("test");
					assert(countRecords() == n * 3 + (autoflush ? i + 1 : 0));
				}
				logger.destroy();
				assert(countRecords() == n * 3 + 3);
			}
		}
		
		// ためられる量を超えると、flushを呼ばなくても書き出す
		path.remove();
		auto logger = new L(path, autoflush: false);
		foreach (i; 0 .. 100)
			logger.info("test");
		assert(countRecords() > 0);
		assert(countRecords() < 100);
		logger.destroy();
		assert(countRecords() == 100);
		
		// 終端がないファイルには追記しない
		path.write("x".replicate(100));
		assertThrown(new L(path));
		assert(path.readText == "x".replicate(100));
	}}
}

// JsonFileLoggerとXmlFileLoggerは、GCで破棄された場合も記録を書き出す
@system unittest
{
	import core.memory: GC;
	import core.thread: Thread;
	import std.algorithm: any, canFind;
	import std.conv: text;
	import std.file: readText;
	import std.meta: AliasSeq;
	import std.range: iota;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	static foreach (L; AliasSeq!(JsonFileLogger, XmlFileLogger))
	{{
		string getPath(size_t i)
		{
			return fs.absolutePath(text(L.stringof, i, ".log"));
		}
		// スタックに参照が残らないように、別のスレッドで作る
		auto th = new Thread({
			foreach (i; 0 .. 20)
				(new L(getPath(i), autoflush: false)).info("test");
		});
		th.start();
		th.join();
		GC.collect();
		// GCの走査は保守的なため、すべてが破棄されるとは限らない
		assert(iota(20).any!(i => getPath(i).readText.canFind("info")));
	}}
}

/*******************************************************************************
 * 
 */
abstract class RotationLogger(BaseLogger): Logger
{
private:
	import core.time: Duration, minutes, MonoTime;
	
	// 失敗が続くと、1件記録するたびにログ全体をコピーすることになるため、間隔を空ける
	Duration _retryInterval = 1.minutes;
	MonoTime _retryTime;
	bool _suspended;
	
	bool canRotate() @safe
	{
		return !_suspended || MonoTime.currTime >= _retryTime;
	}
	
	void suspendRotation() @safe
	{
		_suspended = true;
		_retryTime = MonoTime.currTime + _retryInterval;
	}
	
	// 前回の記録でファイルを開けなかった場合に、もう一度開く
	void openIfClosed() @safe
	{
		if (logger is null)
			logger = createLogger(currFilePath, logLevel, CreateFolder.yes);
	}
	
	// fromの内容をtoへ移す。失敗した場合は、fromの内容を残してfalseを返す
	static bool moveLogFile(string from, string to) @safe
	{
		import std.file: copy, exists, mkdirRecurse, remove, rename;
		import std.path: dirName;
		import std.stdio: File;
		const existed = to.exists;
		try
		{
			mkdirRecurse(to.dirName);
			try
			{
				rename(from, to);
				return true;
			}
			catch (Exception)
			{
				// Windowsでほかのプロセスが開いているファイルは、名前の変更も削除も
				// できないが、切り詰めることはできる
				copy(from, to);
				File(from, "wb").close();
				return true;
			}
		}
		catch (Exception)
		{
			try
			{
				if (!existed && to.exists)
					remove(to);
			}
			catch (Exception)
			{
				// 複製を消せなくても、元のファイルへの記録を優先する
			}
			return false;
		}
	}
protected:
	import voile.handler;
	///
	Logger logger;
	///
	string currFilePath;
	///
	string backupDirPath;
	
	/***************************************************************************
	 * 実際に記録するロガーを作る
	 * 
	 * 最初のファイルを開くときと、ローテーション後のファイルを開くときに呼ばれる。
	 * `BaseLogger` の設定を変える場合にオーバーライドする。
	 * 
	 * 最初の呼び出しは、`RotationLogger` のコンストラクタの中で行われる。そのため、
	 * 派生クラスのコンストラクタが `super` の後で設定するメンバー変数は使用できない。
	 * 
	 * Params:
	 *      fileName     = 開くファイルの名前
	 *      lv           = ログレベル
	 *      createFolder = ファイルを置くフォルダーを作るかどうか
	 * Returns:
	 *      実際に記録するロガー
	 */
	BaseLogger createLogger(string fileName, LogLevel lv, CreateFolder createFolder) @safe
	{
		// @safeではないコンストラクタを持つBaseLoggerも受け付ける
		return (() @trusted => new BaseLogger(fileName, lv, createFolder))();
	}
	
	/***************************************************************************
	 * ログローテート
	 * 
	 * 現在のファイルの名前を変えて退避する。名前を変えられない場合は、内容を退避先へコピーし、
	 * 現在のファイルを0バイトに切り詰める。コピーと切り詰めの間に、ほかのプロセスが同じ
	 * ファイルに書いた記録は失われることがある。
	 * 
	 * どちらもできない場合は、例外を投げずに現在のファイルへの記録を続け、しばらくの間は
	 * ローテーションを試みない。`onRotated` は、成功した場合だけ呼ばれる。
	 * 
	 * Params:
	 *      oldFilePath = ローテーション前のファイルで、バックアップ先に保存するファイル名。
	 *      newFilePath = ローテーション後のファイルで、新しくログを記録し始めるファイル名。
	 */
	void rotate(string oldFilePath, string newFilePath) @trusted
	{
		import std.file: exists, remove;
		import std.path: buildPath, isAbsolute;
		// 現在のファイルを閉じる。開き直しに失敗したときに、破棄したロガーを使わないようにする
		if (logger !is null)
			destroy(logger);
		logger = null;
		
		// バックアップディレクトリの考慮
		auto backupFilePath = oldFilePath;
		if (backupDirPath.length > 0 && !oldFilePath.isAbsolute)
			backupFilePath = backupDirPath.buildPath(oldFilePath);
		
		if (!moveLogFile(currFilePath, backupFilePath))
		{
			suspendRotation();
			openIfClosed();
			return;
		}
		_suspended = false;
		
		// 切り詰めた場合は空のファイルが残るため、別の名前で記録を始めるなら削除する
		if (currFilePath != newFilePath && currFilePath.exists)
		{
			try
				remove(currFilePath);
			catch (Exception)
			{
				// 空のファイルが残っても、記録には影響しない
			}
		}
		
		// 新しいLoggerを開く
		currFilePath = newFilePath;
		openIfClosed();
		
		// ハンドラ呼び出し
		onRotated(oldFilePath, newFilePath);
	}
public:
	///
	Handler!(void delegate(string oldFilePath, string newFilePath)) onRotated;
	
	///
	this(in string fn, const LogLevel lv = LogLevel.all, string backupDir = null) @safe
	{
		this(fn, lv, CreateFolder.yes);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		string backupDir = null) @trusted
	{
		import std.path, std.file;
		super(lv);
		// 最初のファイルにも派生クラスの設定を効かせるため、オーバーライドされた関数を呼び出す
		logger = this.createLogger(fn, lv, createFileNameFolder);
		currFilePath = fn.absolutePath().buildNormalizedPath();
		backupDirPath = backupDir is null ? null : backupDir.absolutePath().buildNormalizedPath();
		if (createFileNameFolder && !backupDirPath.exists)
			mkdirRecurse(backupDirPath);
	}
	
	///
	abstract override void writeLogMsg(ref LogEntry payload);
}

/*******************************************************************************
 * 
 */
class SizeRotationLogger(BaseLogger): RotationLogger!BaseLogger
{
private:
	size_t _threshold;
	
	string makeBackupFilePath() @trusted
	{
		import std.file, std.path, std.conv, std.string, std.format;
		auto baseLogName = currFilePath.baseName(currFilePath.extension);
		auto blobName = baseLogName ~ "-*" ~ currFilePath.extension;
		size_t latestNumber = 0;
		size_t maxSpace = 1;
		auto backupDir = backupDirPath.length > 0 ? backupDirPath : currFilePath.dirName;
		mkdirRecurse(backupDir);
		foreach (de; dirEntries(backupDir, blobName, SpanMode.shallow))
		{
			if (!de.isFile)
				continue;
			auto scannedBaseLogName = de.name.baseName(de.name.extension);
			auto idx = scannedBaseLogName.lastIndexOf("-");
			assert(idx != -1);
			try
			{
				auto number = scannedBaseLogName[idx + 1 .. $].to!size_t();
				if (number > latestNumber)
					latestNumber = number;
			}
			catch (Exception)
				continue;
			if (scannedBaseLogName.length - idx - 1 > maxSpace)
				maxSpace = scannedBaseLogName.length - idx;
		}
		latestNumber++;
		auto oldBaseName = format("%s-%0" ~ to!string(maxSpace) ~ "d%s",
			baseLogName, latestNumber, currFilePath.extension);
		return backupDir.buildPath(oldBaseName);
	}
public:
	///
	this(in string fn, const LogLevel lv = LogLevel.all,
		string backupDir = null, size_t threshold = 16 * 1024 * 1024) @safe
	{
		this(fn, lv, CreateFolder.yes, backupDir, threshold);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		string backupDir = null, size_t threshold = 16 * 1024 * 1024) @trusted
	{
		super(fn, lv, createFileNameFolder, backupDir);
		_threshold = threshold;
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		import std.file: getSize;
		openIfClosed();
		if (canRotate && getSize(currFilePath) >= _threshold)
		{
			string backupFilePath;
			try
				backupFilePath = makeBackupFilePath();
			catch (Exception)
			{
				// 退避先を調べられなくても、現在のファイルへの記録を続ける
				suspendRotation();
			}
			if (backupFilePath.length > 0)
				rotate(backupFilePath, currFilePath);
		}
		logger.writeLogMsg(payload);
	}
}

@system unittest
{
	import std.algorithm, std.range, std.array;
	import core.thread;
	import voile.fs;
	import std.file;
	auto fs = createDisposableDir("ut");
	auto logger = new SizeRotationLogger!TextFileLogger(fs.absolutePath("test.log"), threshold: 128);
	scope (exit)
		logger.logger.destroy();
	
	logger.info("test");
	assert(fs.entries("*.log").walkLength == 1);
	assert(fs.exists("test.log"));
	assert(fs.absolutePath("test.log").getSize() < 128);
	
	logger.info("testtesttesttesttesttesttest");
	assert(fs.entries("*.log").walkLength == 1);
	assert(fs.absolutePath("test.log").getSize() > 128);
	
	Thread.sleep(1.msecs);
	logger.info("testtesttesttesttesttesttest");
	assert(fs.entries("*.log").walkLength == 2);
	assert(fs.exists("test.log"));
	assert(fs.exists("test-1.log"));
	assert(fs.getTimeStamp("test.log") > fs.getTimeStamp("test-1.log"));
	
	logger.info("testtesttesttesttesttesttest");
	logger.info("testtesttesttesttesttesttest");
	assert(fs.entries("*.log").walkLength == 3);
	assert(fs.exists("test-2.log"));
}

@system unittest
{
	import std.range;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	auto logger = new SizeRotationLogger!TextFileLogger(
		fs.absolutePath("test.log"), backupDir: fs.absolutePath("bkup"), threshold: 128);
	scope (exit)
		logger.logger.destroy();
	logger.info("testtesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttest");
	logger.info("testtesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttesttest");
	assert(fs.entries("*.log").walkLength == 1);
	assert(fs.dir("bkup").entries("*.log").walkLength == 1);
	assert(fs.exists("test.log"));
	assert(fs.exists("bkup/test-1.log"));
}

// バッファーを持つロガーでも、しきい値を超えると切り替わる
@system unittest
{
	import std.file: getSize;
	import std.meta: AliasSeq;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	static foreach (L; AliasSeq!(JsonLineFileLogger, CsvFileLogger, TsvFileLogger))
	{{
		auto logger = new SizeRotationLogger!L(fs.absolutePath(L.stringof ~ ".log"), threshold: 10);
		scope (exit)
			logger.logger.destroy();
		logger.info("test");
		assert(!fs.exists(L.stringof ~ "-1.log"));
		logger.info("test");
		assert(fs.exists(L.stringof ~ "-1.log"));
		assert(!fs.exists(L.stringof ~ "-2.log"));
		// 切り替えた後のファイルにも、すぐに書き出される
		assert(fs.absolutePath(L.stringof ~ ".log").getSize > 0);
	}}
}

// createLoggerのオーバーライドは、最初のファイルにも切り替えた後のファイルにも効く
@system unittest
{
	import std.file: getSize;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	auto path = fs.absolutePath("test.jsonl");
	LogLevel[] levels;
	auto logger = new class(path) SizeRotationLogger!JsonLineFileLogger
	{
		this(string fn)
		{
			super(fn, LogLevel.warning, threshold: 0);
		}
		protected override JsonLineFileLogger createLogger(string fn, LogLevel lv, CreateFolder cf)
		{
			levels ~= lv;
			return new JsonLineFileLogger(fn, lv, cf, autoflush: false);
		}
	};
	scope (exit)
		logger.logger.destroy();
	assert(levels == [LogLevel.warning]);
	logger.warning("test");
	assert(levels == [LogLevel.warning, LogLevel.warning]);
	assert(fs.exists("test-1.jsonl"));
	assert(path.getSize == 0);
}

/*******************************************************************************
 * 
 */
class DateRotationLogger(BaseLogger): RotationLogger!BaseLogger
{
	///
	enum LogInterval
	{
		///
		hourly,
		///
		daily,
		///
		weekly,
		///
		monthly,
	}
private:
	import std.datetime;
	SysTime _nextRotateTime;
	SysTime _currRotateTime;
	LogInterval _interval;
	
	SysTime calcPrevRotateTime(SysTime tim) @safe
	{
		final switch (_interval)
		{
		case LogInterval.hourly:
			return SysTime(DateTime(tim.year, tim.month, tim.day, tim.hour, 0, 0));
		case LogInterval.daily:
			return SysTime(DateTime(tim.year, tim.month, tim.day, 0, 0, 0));
		case LogInterval.weekly:
			auto t = SysTime(DateTime(tim.year, tim.month, tim.day, 0, 0, 0));
			return t - days(cast(int)t.dayOfWeek);
		case LogInterval.monthly:
			return SysTime(DateTime(tim.year, tim.month, 1, 0, 0, 0));
		}
	}
	
	SysTime calcNextTime(SysTime tim) @safe
	{
		final switch (_interval)
		{
		case LogInterval.hourly:
			return tim + hours(1);
		case LogInterval.daily:
			return tim + days(1);
		case LogInterval.weekly:
			return tim + days(7);
		case LogInterval.monthly:
			return tim.roll!"months"(1);
		}
	}
	void rollTime() @safe
	{
		_currRotateTime = _nextRotateTime;
		_nextRotateTime = calcNextTime(calcPrevRotateTime(Clock.currTime));
	}
public:
	///
	this(in string fn, const LogLevel lv = LogLevel.all,
		string backupDir = null, LogInterval interval = LogInterval.daily) @safe
	{
		this(fn, lv, CreateFolder.yes, backupDir, interval);
	}
	/// ditto
	this(in string fn, const LogLevel lv, CreateFolder createFileNameFolder,
		string backupDir = null, LogInterval interval = LogInterval.daily) @safe
	{
		super(fn, lv, createFileNameFolder, backupDir);
		auto tim = Clock.currTime;
		_interval = interval;
		_currRotateTime = calcPrevRotateTime(tim);
		_nextRotateTime = calcNextTime(_currRotateTime);
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @safe
	{
		import std.file, std.path, std.format;
		openIfClosed();
		if (payload.timestamp >= _nextRotateTime && canRotate)
		{
			// 失敗した場合は、元の期間の名前で退避できるように、期間を進めずに再試行する
			scope (exit)
			{
				if (!_suspended)
					rollTime();
			}
			auto baseLogName = currFilePath.baseName(currFilePath.extension);
			auto ot = _currRotateTime;
			string oldBaseName;
			final switch (_interval)
			{
			case LogInterval.hourly:
				oldBaseName = format("%s-%04d%02d%02d%02d", baseLogName, ot.year, ot.month, ot.day, ot.hour);
				break;
			case LogInterval.daily:
				oldBaseName = format("%s-%04d%02d%02d", baseLogName, ot.year, ot.month, ot.day);
				break;
			case LogInterval.weekly:
				oldBaseName = format("%s-%04d%02d%02d", baseLogName, ot.year, ot.month, ot.day);
				break;
			case LogInterval.monthly:
				oldBaseName = format("%s-%04d%02d", baseLogName, ot.year, ot.month);
				break;
			}
			auto backupDir = backupDirPath.length > 0 ? backupDirPath : currFilePath.dirName;
			auto oldFilePath = backupDir.buildPath(format("%s%s", oldBaseName, currFilePath.extension));
			size_t dupIndex = 1;
			while (oldFilePath.exists)
			{
				oldFilePath = backupDir.buildPath(
					format("%s-%d%s", oldBaseName, dupIndex, currFilePath.extension));
				dupIndex++;
			}
			rotate(oldFilePath, currFilePath);
		}
		logger.writeLogMsg(payload);
	}
}

@system unittest
{
	import std.algorithm, std.range, std.array;
	import voile.fs;
	import std.datetime;
	import std.file;
	auto fs = createDisposableDir("ut");
	alias LI = DateRotationLogger!TextFileLogger.LogInterval;
	auto logger = new DateRotationLogger!TextFileLogger(fs.absolutePath("test.log"), interval: LI.daily);
	scope (exit)
		logger.logger.destroy();
	auto prev = SysTime(DateTime(2022, 11, 6, 17, 0, 0));
	auto never = SysTime(DateTime(9999, 12, 31, 23, 59, 59));
	auto next = SysTime(DateTime(2024, 11, 7, 15, 0, 0));
	auto currTime = Clock.currTime;
	
	logger._currRotateTime = prev;
	logger._nextRotateTime = never;
	logger.info("test");
	assert(fs.entries("*.log").walkLength == 1);
	assert(fs.exists("test.log"));
	assert(logger._currRotateTime is prev);
	assert(logger._nextRotateTime is never);
	
	logger._nextRotateTime = next;
	logger.info("test");
	assert(fs.entries("*.log").walkLength == 2);
	assert(fs.exists("test.log"));
	assert(fs.exists("test-20221106.log"));
	assert(logger._currRotateTime is next);
	assert(logger._nextRotateTime > currTime);
}

@system unittest
{
	import std.file, std.range;
	import voile.fs;
	import std.datetime;
	auto fs = createDisposableDir("ut");
	
	alias LI = DateRotationLogger!TextFileLogger.LogInterval;
	auto logger = new DateRotationLogger!TextFileLogger(
		fs.absolutePath("test.log"), backupDir: fs.absolutePath("bkup"), interval: LI.daily);
	scope (exit)
		logger.logger.destroy();
	auto prev = SysTime(DateTime(2022, 11, 6, 17, 0, 0));
	auto never = SysTime(DateTime(9999, 12, 31, 23, 59, 59));
	auto next = SysTime(DateTime(2024, 11, 7, 15, 0, 0));
	auto currTime = Clock.currTime;
	
	logger._currRotateTime = prev;
	logger._nextRotateTime = never;
	logger.info("test");
	logger._nextRotateTime = next;
	logger.info("test");
	assert(fs.entries("*.log").walkLength == 1);
	assert(fs.exists("test.log"));
	assert(fs.dir("bkup").entries("*.log").walkLength == 1);
	assert(fs.exists("bkup/test-20221106.log"));
	assert(logger._currRotateTime is next);
	assert(logger._nextRotateTime > currTime);
}

// ほかで開かれているファイルでも、記録を失わずに切り替える
@system unittest
{
	import std.algorithm: count;
	import std.conv: text;
	import std.datetime: DateTime, SysTime;
	import std.file: readText;
	import std.json: parseJSON;
	import std.stdio: File;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	{
		auto path = fs.absolutePath("size.json");
		auto logger = new SizeRotationLogger!JsonFileLogger(path, threshold: 10);
		scope (exit)
			logger.logger.destroy();
		auto other = File(path, "rb");
		foreach (i; 0 .. 4)
			logger.info("record", i);
		foreach (i, name; ["size-1.json", "size-2.json", "size-3.json", "size.json"])
		{
			auto json = fs.absolutePath(name).readText.parseJSON.array;
			assert(json.length == 1);
			assert(json[0]["msg"].str == text("record", i));
		}
		assert(!fs.exists("size-4.json"));
	}
	{
		auto path = fs.absolutePath("date.log");
		auto logger = new DateRotationLogger!TextFileLogger(path);
		scope (exit)
			logger.logger.destroy();
		logger.info("record0");
		auto other = File(path, "rb");
		logger._currRotateTime = SysTime(DateTime(2022, 11, 6));
		logger._nextRotateTime = SysTime(DateTime(2022, 11, 7));
		logger.info("record1");
		logger.info("record2");
		assert(fs.absolutePath("date-20221106.log").readText.count("record") == 1);
		assert(path.readText.count("record") == 2);
	}
}

// 切り替えられない場合は、元のファイルへの記録を続け、間隔を空けて再試行する
@system unittest
{
	import core.time: hours, MonoTime;
	import std.algorithm: count;
	import std.datetime: DateTime, SysTime;
	import std.file: readText, remove, rmdir, write;
	import std.range: walkLength;
	import voile.fs;
	void test(Base)(string name, string rotatedName, void delegate(Base) makeDue)
	{
		auto fs = createDisposableDir("ut");
		auto path = fs.absolutePath(name);
		auto backupDir = fs.absolutePath("bkup");
		size_t created;
		auto logger = new class(path, backupDir) Base
		{
			this(string fn, string dir)
			{
				super(fn, LogLevel.all, dir);
			}
			protected override TextFileLogger createLogger(string fn, LogLevel lv, CreateFolder cf)
			{
				created++;
				return super.createLogger(fn, lv, cf);
			}
		};
		scope (exit)
			logger.logger.destroy();
		size_t rotated;
		logger.onRotated ~= (string oldPath, string newPath)
		{
			assert(oldPath != newPath);
			rotated++;
		};
		logger.info("record0");
		assert(created == 1);
		
		// 退避先のフォルダーと同じ名前のファイルを置いて、失敗させる
		backupDir.rmdir();
		backupDir.write("");
		makeDue(logger);
		logger.info("record1");
		assert(logger._suspended);
		const createdOnFailure = created;
		logger.info("record2");
		assert(created == createdOnFailure);
		assert(path.readText.count("record") == 3);
		assert(fs.entries("*").walkLength == 2);
		assert(rotated == 0);
		
		// 原因を除いても、間隔が過ぎるまでは再試行しない
		backupDir.remove();
		logger.info("record3");
		assert(rotated == 0);
		logger._retryTime = MonoTime.currTime - 1.hours;
		logger.info("record4");
		assert(rotated == 1);
		assert(!logger._suspended);
		assert(fs.absolutePath("bkup/" ~ rotatedName).readText.count("record") == 4);
		assert(path.readText.count("record") == 1);
	}
	alias SL = SizeRotationLogger!TextFileLogger;
	alias DL = DateRotationLogger!TextFileLogger;
	test!SL("size.log", "size-1.log", (SL logger) { logger._threshold = 1; });
	test!DL("date.log", "date-20221106.log", (DL logger)
	{
		logger._currRotateTime = SysTime(DateTime(2022, 11, 6));
		logger._nextRotateTime = SysTime(DateTime(2022, 11, 7));
	});
}

// ファイルを移せない場合は、複製を残さず、元からあった退避先のファイルは消さない
@system unittest
{
	import std.file: exists, readText, write;
	import voile.fs;
	alias RL = RotationLogger!TextFileLogger;
	auto fs = createDisposableDir("ut");
	auto from = fs.absolutePath("from.log");
	auto to = fs.absolutePath("to.log");
	assert(!RL.moveLogFile(from, to));
	assert(!to.exists);
	to.write("keep");
	assert(!RL.moveLogFile(from, to));
	assert(to.readText == "keep");
	from.write("log");
	to = fs.absolutePath("new/to.log");
	assert(RL.moveLogFile(from, to));
	assert(to.readText == "log");
	assert(!from.exists);
	// Windowsでは、メモリマップ中のファイルはコピーできるが、切り詰められない
	version (Windows)
	{
		import std.mmfile: MmFile;
		from.write("log");
		to = fs.absolutePath("mapped.log");
		auto mapped = new MmFile(from);
		assert(!RL.moveLogFile(from, to));
		assert(!to.exists);
		destroy(mapped);
		assert(from.readText == "log");
	}
}

// 切り替えた後のファイルを開けなかった場合は、次の記録で開き直す
@system unittest
{
	import std.algorithm: count;
	import std.exception: assertThrown;
	import std.file: readText;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	auto path = fs.absolutePath("test.log");
	bool fail;
	auto logger = new class(path) SizeRotationLogger!TextFileLogger
	{
		this(string fn)
		{
			super(fn, threshold: 1);
		}
		protected override TextFileLogger createLogger(string fn, LogLevel lv, CreateFolder cf)
		{
			if (fail)
				throw new Exception("test");
			return super.createLogger(fn, lv, cf);
		}
	};
	scope (exit)
		logger.logger.destroy();
	logger.info("record0");
	fail = true;
	assertThrown(logger.info("record1"));
	assertThrown(logger.info("record2"));
	fail = false;
	logger.info("record3");
	assert(fs.absolutePath("test-1.log").readText.count("record0") == 1);
	assert(path.readText.count("record3") == 1);
	
	// onRotatedの例外は、記録の呼び出し元に伝わる
	logger.onRotated ~= (string oldPath, string newPath)
	{
		throw new Exception(oldPath ~ newPath);
	};
	assertThrown(logger.info("record4"));
	assert(fs.exists("test-2.log"));
	assert(!logger._suspended);
}

// DateRotationLoggerは、退避先に同じ名前のファイルがあると番号を付ける
@system unittest
{
	import std.datetime: DateTime, SysTime;
	import std.file: write;
	import voile.fs;
	auto fs = createDisposableDir("ut");
	fs.absolutePath("test-20221106.log").write("");
	auto logger = new DateRotationLogger!TextFileLogger(fs.absolutePath("test.log"));
	scope (exit)
		logger.logger.destroy();
	foreach (name; ["test-20221106-1.log", "test-20221106-2.log"])
	{
		logger._currRotateTime = SysTime(DateTime(2022, 11, 6));
		logger._nextRotateTime = SysTime(DateTime(2022, 11, 7));
		assert(!fs.exists(name));
		logger.info("test");
		assert(fs.exists(name));
	}
}

/*******************************************************************************
 * 
 */
class NamedLogger: MultiLogger
{
	
	/***************************************************************************
	 * ロガーを取得する
	 */
	Logger getLogger(string name) @safe
	{
		import std.algorithm, std.range;
		auto found = logger.find!(l => l.name == name)();
		return found.empty ? null : found.front.logger;
	}
	
	/***************************************************************************
	 * ロガーを追加する
	 * 
	 * 重複チェックをする
	 */
	override void insertLogger(string name, Logger l) @safe
	{
		import std.exception;
		enforce(!getLogger(name));
		super.insertLogger(name, l);
	}
}


/*******************************************************************************
 * 
 */
class DispatchLogger: NamedLogger
{
	import std.regex;
	/***************************************************************************
	 * 
	 */
	struct Filter
	{
	private:
		///
		Regex!char _file;
		///
		Regex!char _moduleName;
		///
		Regex!char _funcName;
		///
		Regex!char _prettyFuncName;
		///
		Regex!char _msg;
		///
		string     _targetName;
		///
		size_t     _lineMax = size_t.max;
		///
		size_t     _lineMin = size_t.min;
		///
		LogLevel   _logLevel = LogLevel.all;
	public:
		///
		inout(Regex!char) file() @safe inout @property
		{
			return _file;
		}
		/// ditto
		void file(string pattern) @safe @property
		{
			_file = regex(pattern);
		}
		/// ditto
		void file(Regex!char r) @safe @property
		{
			_file = r;
		}
		///
		inout(Regex!char) moduleName() @safe inout @property
		{
			return _moduleName;
		}
		/// ditto
		void moduleName(string pattern) @safe @property
		{
			_moduleName = regex(pattern);
		}
		/// ditto
		void moduleName(Regex!char r) @safe @property
		{
			_moduleName = r;
		}
		///
		inout(Regex!char) funcName() @safe inout @property
		{
			return _funcName;
		}
		/// ditto
		void funcName(string pattern) @safe @property
		{
			_funcName = regex(pattern);
		}
		/// ditto
		void funcName(Regex!char r) @safe @property
		{
			_funcName = r;
		}
		///
		inout(Regex!char) prettyFuncName() @safe inout @property
		{
			return _prettyFuncName;
		}
		/// ditto
		void prettyFuncName(string pattern) @safe @property
		{
			_prettyFuncName = regex(pattern);
		}
		/// ditto
		void prettyFuncName(Regex!char r) @safe @property
		{
			_prettyFuncName = r;
		}
		///
		inout(Regex!char) msg() @safe inout @property
		{
			return _msg;
		}
		/// ditto
		void msg(string pattern) @safe @property
		{
			_msg = regex(pattern);
		}
		/// ditto
		void msg(Regex!char r) @safe @property
		{
			_msg = r;
		}
		///
		string targetName() @safe inout @property
		{
			return _targetName;
		}
		/// ditto
		void targetName(string name) @safe @property
		{
			_targetName = name;
		}
		///
		size_t lineMax() @safe const @property
		{
			return _lineMax;
		}
		/// ditto
		void lineMax(size_t num) @safe @property
		{
			_lineMax = num;
		}
		///
		size_t lineMin() @safe const @property
		{
			return _lineMin;
		}
		/// ditto
		void lineMin(size_t num) @safe @property
		{
			_lineMin = num;
		}
		/// ditto
		void setLineSpan(size_t min, size_t max) @safe
		{
			_lineMin = min;
			_lineMax = max;
		}
		///
		LogLevel logLevel() @safe const @property
		{
			return _logLevel;
		}
		/// ditto
		void logLevel(LogLevel lv) @safe @property
		{
			_logLevel = lv;
		}
		
		/***********************************************************************
		 * Constructor
		 */
		this(string targetName,
			string file = null, string moduleName = null,
			string funcName = null, string prettyFuncName = null,
			string msg = null,
			size_t lineMax = size_t.max, size_t lineMin = size_t.min, LogLevel logLevel = LogLevel.all) @safe
		{
			_targetName = targetName;
			if (file)
				_file = regex(file);
			if (moduleName)
				_moduleName = regex(moduleName);
			if (funcName)
				_funcName = regex(funcName);
			if (prettyFuncName)
				_prettyFuncName = regex(prettyFuncName);
			if (msg)
				_msg = regex(msg);
			_lineMax = lineMax;
			_lineMin = lineMin;
			_logLevel = logLevel;
		}
	}
	
private:
	Filter[] _filters;
public:
	/***************************************************************************
	 * 
	 */
	void addFilter(Filter filter) @safe
	{
		_filters ~= filter;
	}
	/***************************************************************************
	 * 
	 */
	override void writeLogMsg(ref LogEntry payload) @safe
	{
		import std.exception;
		foreach (f; _filters)
		{
			bool filtered = true;
			filtered &= (f._file           is Regex!char.init || payload.file.matchFirst(f._file));
			filtered &= (f._moduleName     is Regex!char.init || payload.moduleName.matchFirst(f._moduleName));
			filtered &= (f._funcName       is Regex!char.init || payload.funcName.matchFirst(f._funcName));
			filtered &= (f._prettyFuncName is Regex!char.init || payload.prettyFuncName.matchFirst(f._prettyFuncName));
			filtered &= (f._msg            is Regex!char.init || payload.msg.matchFirst(f._msg));
			filtered &= (f._logLevel <= payload.logLevel);
			filtered &= ((f._lineMax >= payload.line) && (f._lineMin <= payload.line));
			// フィルタにかからない場合は次
			if (!filtered)
				continue;
			if (auto logger = getLogger(f._targetName))
			{
				// 宛先がある場合は、宛先にのみ分配
				logger.writeLogMsg(payload);
				return;
			}
			else
			{
				// 宛先がない場合は全てに分配
				super.writeLogMsg(payload);
				return;
			}
		}
		// 全てのフィルタに引っかからなかった場合は破棄
		return;
	}
}

///
@safe unittest
{
	auto logger = new DispatchLogger;
	with (logger)
	{
		insertLogger("test1", new InMemoryLogger);
		insertLogger("test2", new InMemoryLogger);
		addFilter(Filter("test1", msg: r"test\d{3}"));
		addFilter(Filter("test2", logLevel: LogLevel.warning));
	}
	logger.info("test001");    // -> test1
	logger.trace("aaa");       // -> drop
	logger.warning("xxx");     // -> test2
	logger.warning("test002"); // -> test1
	import std.algorithm: equal, map;
	assert((cast(InMemoryLogger)logger.getLogger("test1")).logStorage.map!"a.msg".equal(["test001", "test002"]));
	assert((cast(InMemoryLogger)logger.getLogger("test2")).logStorage.map!"a.msg".equal(["xxx"]));
}

/*******************************************************************************
 * マルチスレッド同期機構を備えたLogger
 */
class SynchronizedLogger: Logger
{
private:
	Logger _logger;
public:
	///
	this(Logger logger, LogLevel lv = LogLevel.all)
	{
		_logger = logger;
		super(lv);
	}
	/// ditto
	this(shared Logger logger, LogLevel lv = LogLevel.all)
	{
		_logger = cast()logger;
		super(lv);
	}
	/// ditto
	this(Logger logger, LogLevel lv = LogLevel.all) shared
	{
		_logger = cast(shared)logger;
		super(lv);
	}
	/// ditto
	this(shared Logger logger, LogLevel lv = LogLevel.all) shared
	{
		_logger = logger;
		super(lv);
	}
	
	///
	override void writeLogMsg(ref LogEntry payload) @trusted
	{
		synchronized (_logger)
			_logger.writeLogMsg(payload);
	}
}


/*******************************************************************************
 * クラス内で使用するロガーを切り替えるためのミックスインテンプレート
 */
mixin template Logging(loggerAlias...)
{
	private import std.string: format;
	private import std.logger: Logger, LogLevel;
	static if (loggerAlias.length == 1 && is(typeof(loggerAlias[0]): Logger))
	{
		private pragma(inline) typeof(loggerAlias[0]) logger() @trusted const
		{
			return cast()loggerAlias[0];
		}
	}
	else
	{
		private Logger _logger;
		private pragma(inline) Logger logger() @trusted const
		{
			return cast()_logger;
		}
	}
	private pragma(inline) void log(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const
	{
		static assert(Args.length != 0);
		static if (fmt is null)
		{
			static if (Args.length == 1)
			{
				logger.log!(Args[0])(logger.logLevel, args, line, file, funcName, prettyFuncName, moduleName);
			}
			else static if (is(Args[0]: const LogLevel))
			{
				logger.log!(Args[1])(args, line, file, funcName, prettyFuncName, moduleName);
			}
			else
			{
				logger.log!(line, file, funcName, prettyFuncName, moduleName)(logger.logLevel, args);
			}
		}
		else
		{
			static if (Args.length > 1 && is(Args[0]: const LogLevel))
			{
				logger.log!string(args[0], format!fmt(args[1..$]), line, file, funcName, prettyFuncName, moduleName);
			}
			else
			{
				logger.log!string(logger.logLevel, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
			}
			
		}
	}
	private pragma(inline) void trace(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const
	{
		static assert(Args.length != 0);
		static if (fmt is null)
		{
			static if (Args.length > 1)
			{
				logger.log!(line, file, funcName, prettyFuncName, moduleName)(LogLevel.trace, args);
			}
			else
			{
				logger.log!(Args[0])(LogLevel.trace, args, line, file, funcName, prettyFuncName, moduleName);
			}
		}
		else
		{
			logger.log!string(LogLevel.trace, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
		}
	}
	private pragma(inline) void info(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const
	{
		static assert(Args.length != 0);
		static if (fmt is null)
		{
			static if (Args.length > 1)
			{
				logger.log!(line, file, funcName, prettyFuncName, moduleName)(LogLevel.info, args);
			}
			else
			{
				logger.log!(Args[0])(LogLevel.info, args, line, file, funcName, prettyFuncName, moduleName);
			}
		}
		else
		{
			logger.log!string(LogLevel.info, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
		}
	}
	private pragma(inline) void warning(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const nothrow
	{
		static assert(Args.length != 0);
		try
		{
			static if (fmt is null)
			{
				static if (Args.length > 1)
				{
					logger.log!(line, file, funcName, prettyFuncName, moduleName)(LogLevel.warning, args);
				}
				else
				{
					logger.log!(Args[0])(LogLevel.warning, args, line, file, funcName, prettyFuncName, moduleName);
				}
			}
			else
			{
				logger.log!string(LogLevel.warning, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
			}
		}
		catch (Exception)
		{
			// なにもしない
		}
	}
	private pragma(inline) void error(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const nothrow
	{
		static assert(Args.length != 0);
		try
		{
			static if (fmt is null)
			{
				static if (Args.length > 1)
				{
					logger.log!(line, file, funcName, prettyFuncName, moduleName)(LogLevel.error, args);
				}
				else
				{
					logger.log!(Args[0])(LogLevel.error, args, line, file, funcName, prettyFuncName, moduleName);
				}
			}
			else
			{
				logger.log!string(LogLevel.error, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
			}
		}
		catch (Exception)
		{
			// なにもしない
		}
	}
	private pragma(inline) void fatal(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const nothrow
	{
		static assert(Args.length != 0);
		try
		{
			static if (fmt is null)
			{
				static if (Args.length > 1)
				{
					logger.log!(line, file, funcName, prettyFuncName, moduleName)(LogLevel.fatal, args);
				}
				else
				{
					logger.log!(Args[0])(LogLevel.fatal, args, line, file, funcName, prettyFuncName, moduleName);
				}
			}
			else
			{
				logger.log!string(LogLevel.fatal, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
			}
		}
		catch (Exception)
		{
			// なにもしない
		}
	}
	private pragma(inline) void critical(string fmt = null, int line = __LINE__, string file = __FILE__,
		string funcName = __FUNCTION__,
		string prettyFuncName = __PRETTY_FUNCTION__,
		string moduleName = __MODULE__, Args...)(Args args) const nothrow
	{
		static assert(Args.length != 0);
		try
		{
			static if (fmt is null)
			{
				static if (Args.length > 1)
				{
					logger.log!(line, file, funcName, prettyFuncName, moduleName)(LogLevel.critical, args);
				}
				else
				{
					logger.log!(Args[0])(LogLevel.critical, args, line, file, funcName, prettyFuncName, moduleName);
				}
			}
			else
			{
				logger.log!string(LogLevel.critical, format!fmt(args), line, file, funcName, prettyFuncName, moduleName);
			}
		}
		catch (Exception)
		{
			// なにもしない
		}
	}
}


/*******************************************************************************
 * 名前からロガーを取得する
 */
Logger getLogger(string name, Logger defaultLogger = cast()sharedLog) @trusted
{
	auto logger = cast(NamedLogger)cast()sharedLog;
	if (!logger)
		return defaultLogger;
	auto named = logger.getLogger(name);
	if (!named)
		return defaultLogger;
	return named;
}

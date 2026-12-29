/*******************************************************************************
 * HTTPクライアント
 * 
 * 通信を伴う処理を、ダミー実装へ差し替えて安定してテストできるようにする。
 * - `HttpClient` : 設定、実行、結果取得を提供する基底クラス
 * - `HttpClientCurl` : `std.net.curl` による実装
 * - `HttpClientDummy` : 登録した応答を順に返すテスト用の実装
 * - `HttpMockServer` : 通信を含めて確認するためのテスト用サーバー
 * 
 * タイムアウトは `HttpClient.setTimeout` で設定できる。
 * 実行中の `perform` は、 `HttpClient.cancel` で別のスレッドから中断できる。
 * 
 * ストリーム形式のレスポンスは、受信ハンドラを設定して `perform` を呼ぶと受信した順に処理できる。
 * - `setServerSentEventHandler` : Server-Sent Events(OpenAI互換APIなど)
 * - `setResponseLineHandler` : 改行区切り(NDJSON、JSONLなど)
 * - `setResponseChunkHandler` : 任意のバイト列
 * 
 * Attention:
 *      `HttpClientCurl` の実行には libcurl が必要。libcurl のライセンスに注意すること。
 */
module voile.httpc;

import core.time : Duration;
import std.exception : enforce;
import std.json : JSONValue, JSONType, JSONOptions, parseJSON;
import std.logger : Logger;

/*******************************************************************************
 * `HttpClient.cancel` により中断した `HttpClient.perform` が送出する例外
 * 
 * 通信エラーやタイムアウトと区別できるように、 `std.net.curl` の例外とは継承関係を持たない。
 * 通信エラーを伴う場合は、元の例外を `next` に持つ。
 */
class HttpCancelledException: Exception
{
	/***************************************************************************
	 * コンストラクタ
	 */
	this(Throwable next = null, string file = __FILE__, size_t line = __LINE__) @safe pure nothrow @nogc
	{
		super("The request was cancelled.", file, line, next);
	}
}

/*******************************************************************************
 * HTTPクライアントの基底クラス
 * 
 * 派生クラスは `performImpl` で通信を実装する。
 * `cancel` を除き、同一インスタンスを複数スレッドから同時に使用することはできない。
 */
abstract class HttpClient
{
	/***************************************************************************
	 * HTTPメソッド
	 */
	enum Method
	{
		/// GET
		get,
		/// POST
		post,
	}
	
	/***************************************************************************
	 * 次のリクエストから追加するCookie
	 */
	static struct Cookie
	{
		/// 名前
		string name;
		/// 値
		string value;
		/// ドメイン
		string domain;
		/// サブドメインにも送信するか
		bool includeSubdomains;
	}
	
	/***************************************************************************
	 * Server-Sent Eventsの1件のイベント
	 */
	static struct ServerSentEvent
	{
		/// イベントの種類。指定がなければ `message`
		string event;
		/// データ。複数の `data` 行は改行で連結する。
		string data;
		/// 最後に受け取ったID。受け取っていなければ `null`
		string id;
	}
	
	/***************************************************************************
	 * レスポンスの受信ハンドラ
	 * 
	 * `true` を返すと受信を継続し、 `false` を返すと中断する。
	 * `chunk` と `line` は呼び出し中のみ有効なため、保持する場合は複製すること。
	 */
	alias ChunkHandler = bool delegate(scope const(ubyte)[] chunk) @safe;
	/// ditto
	alias LineHandler = bool delegate(scope const(char)[] line) @safe;
	/// ditto
	alias ServerSentEventHandler = bool delegate(ServerSentEvent ev) @safe;
	
	/***************************************************************************
	 * 送信するリクエストの内容
	 */
	static struct Request
	{
		/// URL
		string url;
		/// HTTPメソッド
		Method method;
		/// リクエストヘッダ。認証ヘッダとContent-Typeを含む。
		string[string] headers;
		/// 本文。GETの場合は空。
		immutable(ubyte)[] content;
		/// プロキシのURL。`null` は未指定、空文字列はプロキシを使用しない。
		string proxyUrl;
		/// プロキシのユーザー名
		string proxyUser;
		/// プロキシのパスワード
		string proxyPassword;
		/// `setProxy` が呼ばれたか
		bool proxySpecified;
		/// `setRedirect` が呼ばれたか
		bool redirectSpecified;
		/// リダイレクトを追従するか
		bool redirect = true;
		/// 全体のタイムアウト。 `Duration.max` は未設定、 `Duration.zero` は上限なし
		Duration operationTimeout = Duration.max;
		/// 接続のタイムアウト。 `Duration.max` は未設定、 `Duration.zero` はlibcurlの既定
		Duration connectTimeout = Duration.max;
		/// 無通信のタイムアウト。 `Duration.max` は未設定、 `Duration.zero` は上限なし
		Duration dataTimeout = Duration.max;
		/// Cookieをすべて消去してから実行するか
		bool clearCookies;
		/// 今回追加するCookie
		Cookie[] newCookies;
		/***********************************************************************
		 * 本文の受信先。受信ハンドラがない場合は `null`
		 * 
		 * `performImpl` は本文を受信するたびに、ステータスとヘッダを `head` に設定して呼び出し、
		 * `false` が返れば通信を中断する。呼び出した本文は戻り値の `content` に含めなくてよい。
		 */
		bool delegate(in Response head, scope const(ubyte)[] chunk) @safe receive;
		
		/***********************************************************************
		 * 名前の大文字小文字を区別せずにヘッダの値を取得する
		 * 
		 * Returns:
		 *      ヘッダの値。存在しない場合は `null`
		 */
		string header(string name) const @safe
		{
			import std.uni : icmp;
			foreach (key, value; headers)
			{
				if (icmp(key, name) == 0)
					return value;
			}
			return null;
		}
	}
	
	/***************************************************************************
	 * 受信したレスポンスの内容
	 */
	static struct Response
	{
		/// ステータスコード
		uint code;
		/// ステータスの説明
		string reason;
		/// レスポンスヘッダ
		string[string] headers;
		/// 本文
		immutable(ubyte)[] content;
		/// `Set-Cookie` ヘッダの値。リダイレクト中のものも含む。
		string[] setCookies;
	}
	
private:
	string             _url;
	Method             _method;
	string[string]     _headers;
	immutable(ubyte)[] _content;
	string             _contentType;
	string             _authorization;
	string             _proxyUrl;
	string             _proxyUser;
	string             _proxyPassword;
	Logger             _logger;
	Response           _response;
	bool               _proxySpecified;
	bool               _redirectSpecified;
	bool               _redirect = true;
	Duration           _operationTimeout = Duration.max;
	Duration           _connectTimeout = Duration.max;
	Duration           _dataTimeout = Duration.max;
	bool               _clearCookies;
	Cookie[]           _newCookies;
	string[string]     _receivedCookies;
	ChunkHandler       _chunkHandler;
	LineHandler        _lineHandler;
	ServerSentEventHandler _eventHandler;
	bool               _receiving;
	bool               _receiveAborted;
	size_t             _receivedLength;
	shared bool        _cancelled;
	
	// ハンドラが送出した例外を隠さないように、それがある場合は中断を報告しない
	void _checkCancelled(in StreamReceiver receiver) const @safe
	{
		if (cancelRequested && (receiver is null || receiver.thrown is null))
			throw new HttpCancelledException;
	}
	
	bool _hasHandler() const @safe
	{
		return _chunkHandler !is null || _lineHandler !is null || _eventHandler !is null;
	}
	
	void _setHandlers(ChunkHandler chunk, LineHandler line, ServerSentEventHandler event) @safe
	{
		_chunkHandler = chunk;
		_lineHandler  = line;
		_eventHandler = event;
	}
	
	static string[string] _normalizeHeaders(in string[string] src) @safe
	{
		import std.uni : toLower;
		string[string] headers;
		foreach (name, value; src)
		{
			auto key = name.toLower();
			if (auto p = key in headers)
			{
				*p ~= ", " ~ value;
			}
			else
			{
				headers[key] = value;
			}
		}
		return headers;
	}
	
	// 受信ハンドラからステータスとヘッダを参照できるように、受信の開始時点で反映する
	void _setResponseHead(in Response head) @safe
	{
		_response.code    = head.code;
		_response.reason  = head.reason;
		_response.headers = _normalizeHeaders(head.headers);
	}
	
	void _storeCookie(string line) @safe
	{
		const cookie = _parseSetCookie(line);
		if (cookie.name is null)
			return;
		if (cookie.expired)
		{
			_receivedCookies.remove(cookie.name[]);
		}
		else
		{
			_receivedCookies[cookie.name] = cookie.value;
		}
	}
	
	static void _checkHeaderText(string str) @safe
	{
		import std.algorithm : canFind;
		// 改行を含む値はヘッダの追加(ヘッダインジェクション)に悪用できるため拒否する
		enforce(!str.canFind('\r') && !str.canFind('\n'), "HTTP header must not contain CR or LF.");
	}
	
	void _setContent(immutable(ubyte)[] content, string contentType) @safe
	{
		_checkHeaderText(contentType);
		_content     = content;
		_contentType = contentType;
		_method      = Method.post;
	}
	
	Request _createRequest() @safe
	{
		Request req;
		req.url           = _url;
		req.method        = _method;
		req.proxyUrl      = _proxyUrl;
		req.proxyUser     = _proxyUser;
		req.proxyPassword = _proxyPassword;
		foreach (name, value; _headers)
			req.headers[name] = value;
		req.proxySpecified    = _proxySpecified;
		req.redirectSpecified = _redirectSpecified;
		req.redirect          = _redirect;
		req.operationTimeout  = _operationTimeout;
		req.connectTimeout    = _connectTimeout;
		req.dataTimeout       = _dataTimeout;
		req.clearCookies      = _clearCookies;
		foreach (cookie; _newCookies)
		{
			auto c = cookie;
			// ドメイン省略時は、意図しないサーバーへ送らないように今回の接続先に限定する
			if (c.domain is null)
				c.domain = _splitUrl(_url).host;
			req.newCookies ~= c;
		}
		if (_authorization !is null && req.header("Authorization") is null)
			req.headers["Authorization"] = _authorization;
		if (_method == Method.post)
		{
			req.content = _content;
			if (_contentType !is null && req.header("Content-Type") is null)
				req.headers["Content-Type"] = _contentType;
		}
		return req;
	}
	
	static void _checkTimeout(Duration d, string name) @safe
	{
		enforce(d >= Duration.zero, "Timeout must not be negative: " ~ name);
	}
	
	// 受信ハンドラがあると本文が蓄積されず、戻り値を作れない
	void _checkNoHandler() const @safe
	{
		enforce(!_hasHandler, "Use perform() when a response handler is set.");
	}
	
	T _convertResponse(T)()
	{
		enforce(_response.code >= 200 && _response.code < 300,
			"HTTP request failed: " ~ _statusText(_response) ~ " " ~ _maskUrl(_url));
		static if (is(T == immutable(ubyte)[]))
		{
			return _response.content;
		}
		else static if (is(T == string))
		{
			import std.utf : validate;
			auto str = cast(string)_response.content;
			validate(str);
			return str;
		}
		else static if (is(T == JSONValue))
		{
			return parseJSON(cast(string)_response.content);
		}
		else
		{
			import voile.json : deserializeFromJson;
			return deserializeFromJson!T(parseJSON(cast(string)_response.content));
		}
	}
	
	void _logRequest(in Request req) @safe
	{
		if (_logger is null)
			return;
		_logger.tracef("HTTP %s Request: url=%s proxy=%s headers=%s body=%s",
			_methodName(req.method), _maskUrl(req.url), _maskUrl(req.proxyUrl),
			_maskHeaders(req.headers), _bodyText(req.header("Content-Type"), req.content));
	}
	
	void _logResponse(in Request req) @safe
	{
		if (_logger is null)
			return;
		_logger.infof("HTTP %s: url=%s status=%s length=%s",
			_methodName(req.method), _maskUrl(req.url), _statusText(_response),
			_response.content.length + _receivedLength);
		_logger.tracef("HTTP %s Response: headers=%s body=%s",
			_methodName(req.method), _maskHeaders(_response.headers),
			_bodyText(responseHeader("content-type"), _response.content));
	}
	
protected:
	/***************************************************************************
	 * 通信を実行する
	 * 
	 * Params:
	 *      req = 送信するリクエスト
	 * Returns:
	 *      受信したレスポンス。ヘッダ名の正規化は呼び出し元で行う。
	 * Throws:
	 *      通信に失敗した場合は例外
	 */
	abstract Response performImpl(Request req) @safe;
	
	/***************************************************************************
	 * `cancel` により中断が指示されているか
	 * 
	 * 時間のかかる `performImpl` は定期的に確認し、 `true` であれば例外を投げて通信を終えること。
	 * 投げた例外は `HttpCancelledException` に置き換えられ、その `next` に保持される。
	 */
	bool cancelRequested() const @safe nothrow @nogc
	{
		import core.atomic : atomicLoad;
		return atomicLoad(_cancelled);
	}
	
public:
	/***************************************************************************
	 * URL
	 */
	void url(string value) @safe
	{
		_url = value;
	}
	/// ditto
	string url() const @safe
	{
		return _url;
	}
	
	/***************************************************************************
	 * HTTPメソッド。既定値はGET。
	 */
	void method(Method value) @safe
	{
		_method = value;
	}
	/// ditto
	Method method() const @safe
	{
		return _method;
	}
	
	/***************************************************************************
	 * Basic認証を設定する
	 * 
	 * `setBearer` とは後から呼んだ方が有効になる。
	 */
	void setAuthorize(string user, string password) @safe
	{
		import std.base64 : Base64;
		import std.string : representation;
		_authorization = "Basic " ~ Base64.encode((user ~ ":" ~ password).representation).idup;
	}
	
	/***************************************************************************
	 * Bearer認証を設定する
	 * 
	 * `setAuthorize` とは後から呼んだ方が有効になる。
	 */
	void setBearer(string token) @safe
	{
		_checkHeaderText(token);
		_authorization = "Bearer " ~ token;
	}
	
	/***************************************************************************
	 * プロキシを設定する
	 * 
	 * 未設定の場合、`HttpClientCurl` は環境変数のプロキシ設定に従う。
	 * 
	 * Params:
	 *      proxyUrl = プロキシのURL。空文字列を指定するとプロキシを使用しない。
	 *      user     = 認証のユーザー名
	 *      password = 認証のパスワード
	 */
	void setProxy(string proxyUrl) @safe
	{
		setProxy(proxyUrl, null, null);
	}
	/// ditto
	void setProxy(string proxyUrl, string user, string password) @safe
	{
		_proxySpecified = true;
		_proxyUrl      = proxyUrl;
		_proxyUser     = user;
		_proxyPassword = password;
	}
	
	/***************************************************************************
	 * リダイレクトを追従するかを設定する
	 * 
	 * 既定は追従する。追従しない場合は3xxのレスポンスを結果とする。
	 */
	void setRedirect(bool enabled) @safe
	{
		_redirectSpecified = true;
		_redirect          = enabled;
	}
	
	/***************************************************************************
	 * Cookieの初期値を設定する
	 * 
	 * 次の `perform` から有効になる。
	 * 
	 * Params:
	 *      name   = 名前
	 *      value  = 値
	 *      domain = 送信先のドメイン(サブドメインを含む)。省略時は次に実行するURLのホストのみ。
	 */
	void setCookie(string name, string value, string domain = null) @safe
	{
		import std.algorithm : canFind;
		enforce(name.length > 0 && !name.canFind('='), "Invalid cookie name.");
		foreach (str; [name, value, domain])
		{
			_checkHeaderText(str);
			enforce(!str.canFind(';') && !str.canFind('\t'), "Cookie must not contain ';' or TAB.");
		}
		_newCookies ~= Cookie(name, value, domain, domain !is null);
	}
	
	/***************************************************************************
	 * サーバーから受け取ったCookieの値を取得する
	 * 
	 * Returns:
	 *      最後に受け取った値。受け取っていないか、期限切れを指示された場合は `null`
	 */
	string getCookie(string name) const @safe
	{
		if (auto p = name in _receivedCookies)
			return *p;
		return null;
	}
	
	/***************************************************************************
	 * すべてのCookieを消去する
	 */
	void clearCookies() @safe
	{
		_clearCookies    = true;
		_newCookies      = null;
		_receivedCookies = null;
	}
	
	/***************************************************************************
	 * リクエストヘッダを設定する
	 * 
	 * 名前の大文字小文字を区別せずに上書きする。
	 * ここで指定した `Authorization` と `Content-Type` は、自動で設定する値より優先する。
	 */
	void setRequestHeader(string name, string value) @safe
	{
		import std.uni : icmp;
		_checkHeaderText(name);
		_checkHeaderText(value);
		foreach (key; _headers.keys)
		{
			if (icmp(key, name) == 0)
				_headers.remove(key);
		}
		_headers[name] = value;
	}
	
	/***************************************************************************
	 * リクエストの本文を設定する
	 * 
	 * 呼び出すとメソッドはPOSTになる。
	 * 
	 * Params:
	 *      jv     = `application/json` として送信する値
	 *      str    = `text/plain; charset=utf-8` として送信する文字列
	 *      binary = 送信するバイナリ
	 *      mime   = バイナリのContent-Type
	 */
	void setRequestBody(JSONValue jv) @safe
	{
		import std.string : representation;
		auto str = (() @trusted => jv.toString(JSONOptions.doNotEscapeSlashes))();
		_setContent(str.representation, "application/json");
	}
	/// ditto
	void setRequestBody(string str) @safe
	{
		import std.string : representation;
		_setContent(str.representation, "text/plain; charset=utf-8");
	}
	/// ditto
	void setRequestBody(immutable(ubyte)[] binary, string mime = "application/octet-stream") @safe
	{
		_setContent(binary, mime);
	}
	
	/***************************************************************************
	 * ロガーを設定する
	 * 
	 * 未設定の場合はログを出力しない。
	 * 認証情報とCookieのヘッダ、URL内の認証情報は伏せて出力する。
	 * 
	 * Attention:
	 *      本文、URLのクエリ、独自のヘッダはそのまま出力する。
	 */
	void setLogger(Logger logger) @safe
	{
		_logger = logger;
	}
	
	/***************************************************************************
	 * リクエストを実行する
	 * 
	 * HTTPのエラーステータスは例外にしないため、 `statusCode` で判定すること。
	 * 
	 * Throws:
	 *      URL未設定の場合、通信に失敗した場合は例外。
	 *      `cancel` により中断した場合は `HttpCancelledException`
	 */
	void perform() @safe
	{
		// 受信ハンドラ内からの実行は、受信中の状態を壊すため拒否する
		enforce(!_receiving, "Cannot perform while receiving a response.");
		_response       = Response.init;
		_receiveAborted = false;
		_receivedLength = 0;
		_checkCancelled(null);
		enforce(_url.length > 0, "URL is not set.");
		auto req = _createRequest();
		StreamReceiver receiver;
		if (_hasHandler)
		{
			receiver = new StreamReceiver(_chunkHandler, _lineHandler, _eventHandler, &_setResponseHead);
			req.receive = (in Response head, scope const(ubyte)[] chunk)
			{
				return !cancelRequested && receiver.receive(head, chunk);
			};
		}
		_logRequest(req);
		Response res;
		// Cookieの反映は通信の前に行われるため、失敗しても再度は適用しない
		scope (exit)
		{
			_clearCookies = false;
			_newCookies   = null;
			_receiving    = false;
		}
		_receiving = true;
		try
		{
			res = performImpl(req);
			_checkCancelled(receiver);
			if (receiver !is null)
				receiver.complete(res);
			// 最後の行を渡したハンドラが中断を指示することがあるため、改めて確認する
			_checkCancelled(receiver);
		}
		catch (Exception ex)
		{
			Exception e = ex;
			if (cancelRequested && cast(HttpCancelledException)ex is null)
				e = new HttpCancelledException(ex);
			if (_logger !is null)
				_logger.warningf("HTTP %s Error: url=%s %s", _methodName(req.method), _maskUrl(req.url), e.msg);
			// 受信途中の失敗でも、ステータスとヘッダに加えて、蓄積した本文を参照できるようにする
			if (receiver !is null)
				_response.content = receiver.content;
			throw e;
		}
		res.headers = _normalizeHeaders(res.headers);
		_response   = res;
		if (receiver !is null)
		{
			_receiveAborted = receiver.aborted;
			_receivedLength = receiver.streamedLength;
		}
		foreach (line; res.setCookies)
			_storeCookie(line);
		_logResponse(req);
		if (receiver !is null && receiver.thrown !is null)
			throw receiver.thrown;
	}
	
	/***************************************************************************
	 * 実行中の `perform` を中断する
	 * 
	 * 別のスレッドや受信ハンドラから呼び出せる。 `perform` の終了は待たない。
	 * 中断した `perform` は `HttpCancelledException` を投げる。
	 * 応答をすべて受信していても、 `perform` が終わる前であれば中断とする。
	 * 
	 * 直前の指示を取りこぼさないように、中断した状態は `clearRequest` を呼ぶまで保つ。
	 * その間の `perform` は、通信せずに `HttpCancelledException` を投げる。
	 * 
	 * 繰り返し実行するスレッドを確実に止めるには、終了のフラグを立ててから `cancel` を呼び、
	 * 実行する側は `clearRequest` の後でフラグを確認してから `perform` を呼ぶこと。
	 */
	void cancel() @safe nothrow @nogc
	{
		import core.atomic : atomicStore;
		atomicStore(_cancelled, true);
	}
	
	///
	@safe unittest
	{
		import std.exception : assertThrown;
		auto client = new HttpClientDummy;
		client.addDummyResponse("test");
		client.url = "http://localhost/";
		client.cancel();
		assertThrown!HttpCancelledException(client.perform());
		
		// clearRequest で中断した状態を解除すると、再び実行できる
		client.clearRequest();
		client.url = "http://localhost/";
		assert(client.performGet!string() == "test");
	}
	
	/***************************************************************************
	 * 受信した順にバイト列を受け取るハンドラを設定する
	 * 
	 * 受信ハンドラは3種類のうち最後に設定した1つが有効で、 `null` を指定すると解除する。
	 * `clearRequest` でも解除する。
	 * 
	 * - ステータスが2xxの場合のみ呼び出す。それ以外の本文は `data` で取得する。
	 * - ハンドラに渡した本文は `data` に蓄積しない。
	 * - ハンドラ内で `statusCode` と `responseHeader` を参照できる。
	 * - `false` を返した中断は例外にしない。 `receiveAborted` で判定する。
	 * - ハンドラが送出した例外は、受信を中断して `perform` から再送出する。
	 * - ハンドラ内から同じインスタンスの `perform` と `clearRequest` は呼び出せない。
	 * 
	 * 受け取る単位は通信の都合で決まり、JSONやUTF-8の文字の境界とは一致しない。
	 * 全体のタイムアウトはストリームの受信にも適用されるため、長い場合は `setTimeout` で無通信のみを指定する。
	 * 
	 * Params:
	 *      handler = 受信ハンドラ
	 */
	void setResponseChunkHandler(ChunkHandler handler) @safe
	{
		_setHandlers(handler, null, null);
	}
	
	/***************************************************************************
	 * 受信した本文を1行ずつ受け取るハンドラを設定する
	 * 
	 * 行の区切りはLFまたはCRLFで、区切りは渡さない。空行と、改行のない最後の行も渡す。
	 * UTF-8の検証はしない。その他の動作は `setResponseChunkHandler` と同じ。
	 * 
	 * Params:
	 *      handler = 受信ハンドラ
	 */
	void setResponseLineHandler(LineHandler handler) @safe
	{
		_setHandlers(null, handler, null);
	}
	
	/***************************************************************************
	 * Server-Sent Eventsを1件ずつ受け取るハンドラを設定する
	 * 
	 * 空行で区切られたイベントのうち `data` を持つものを渡す。
	 * 空行がないまま終わったイベントは破棄する。再接続はしない。
	 * OpenAI互換APIの `[DONE]` も `data` としてそのまま渡す。
	 * レスポンスのContent-Typeは確認しない。その他の動作は `setResponseChunkHandler` と同じ。
	 * 
	 * Params:
	 *      handler = 受信ハンドラ
	 */
	void setServerSentEventHandler(ServerSentEventHandler handler) @safe
	{
		_setHandlers(null, null, handler);
	}
	
	///
	@safe unittest
	{
		auto client = new HttpClientDummy;
		client.addDummyStreamResponse(["data: Hel", "lo\n\ndata: [DONE]\n\n"]);
		client.url = "http://localhost/v1/chat/completions";
		client.setRequestBody(`{"stream":true}`);
		string[] received;
		client.setServerSentEventHandler((ev)
		{
			// [DONE] で中断せずに終端まで受信すると、接続を再利用できる
			if (ev.data != "[DONE]")
				received ~= ev.data;
			return true;
		});
		client.perform();
		assert(received == ["Hello"]);
	}
	
	/***************************************************************************
	 * 直前の `perform` が受信ハンドラにより中断されたか
	 */
	bool receiveAborted() const @safe
	{
		return _receiveAborted;
	}
	
	/***************************************************************************
	 * タイムアウトを設定する
	 * 
	 * 呼び出しのたびに、3つの設定をすべて置き換える。1引数の版は、 `connect` と `data` を未設定にする。
	 * `clearRequest` では解除せず、クライアントに保持する。
	 * 超過した場合は、 `perform` が `std.net.curl.CurlTimeoutException` を投げる。
	 * 
	 * 未設定にすると、以降は値を上書きしない。以前に設定した値は、 `std.net.curl` の既定に戻す。
	 * 既定は、全体が上限なし、接続がlibcurlの既定(約300秒)、無通信が2分である。
	 * `createHttpClient` に渡した `HTTP` の事前設定は、一度でも設定すると復元できない。
	 * `HttpClientDummy` は、設定値を記録するのみで超過は判定しない。
	 * 
	 * Params:
	 *      operation = 名前解決、接続、送受信を含む全体の上限。ミリ秒単位。
	 *                  ストリームの受信も対象のため、長いストリームでは `data` のみを指定すること。
	 *                  `Duration.max` は未設定、 `Duration.zero` は上限なし
	 *      connect   = 接続の確立までの上限。ミリ秒単位。
	 *                  `Duration.max` は未設定、 `Duration.zero` はlibcurlの既定
	 *      data      = 通信量が1秒あたり1バイト未満の状態が続く時間の上限。
	 *                  秒単位で、1秒未満は1秒に切り上げる。 `Duration.max` は未設定、 `Duration.zero` は上限なし
	 * Throws:
	 *      負の値がある場合は例外。その場合は設定を変更しない。
	 */
	void setTimeout(Duration operation) @safe
	{
		setTimeout(operation, Duration.max, Duration.max);
	}
	/// ditto
	void setTimeout(Duration operation, Duration connect, Duration data) @safe
	{
		_checkTimeout(operation, "operation");
		_checkTimeout(connect, "connect");
		_checkTimeout(data, "data");
		_operationTimeout = operation;
		_connectTimeout   = connect;
		_dataTimeout      = data;
	}
	
	/***************************************************************************
	 * 次のリクエストのために初期化する
	 * 
	 * URL、メソッド、リクエストヘッダ、本文、受信ハンドラ、前回のレスポンスを消去する。
	 * 認証、プロキシ、リダイレクト、Cookie、ロガーの設定は保持する。
	 * `cancel` により中断した状態も解除する。
	 */
	void clearRequest() @safe
	{
		import core.atomic : atomicStore;
		enforce(!_receiving, "Cannot clear the request while receiving a response.");
		atomicStore(_cancelled, false);
		_setHandlers(null, null, null);
		_receiveAborted = false;
		_url         = null;
		_method      = Method.get;
		_headers     = null;
		_content     = null;
		_contentType = null;
		_response    = Response.init;
	}
	
	/***************************************************************************
	 * GETを実行して本文を取得する
	 * 
	 * `performGet` と `performPost` はテンプレートのため、派生クラスでオーバーライドできない。
	 * 
	 * Params:
	 *      T = 戻り値の型。 `immutable(ubyte)[]`、`string`、`JSONValue` のほか、
	 *          `voile.json.deserializeFromJson` で変換できる型
	 * Throws:
	 *      通信や変換に失敗した場合、ステータスが2xx以外の場合、受信ハンドラが設定されている場合は例外
	 */
	T performGet(T)()
	{
		_checkNoHandler();
		method = Method.get;
		perform();
		return _convertResponse!T();
	}
	
	/***************************************************************************
	 * 本文を設定してPOSTを実行し、レスポンスの本文を取得する
	 * 
	 * 引数は `setRequestBody` と同じ。戻り値と例外は `performGet` と同じ。
	 */
	T performPost(T)(JSONValue jv)
	{
		_checkNoHandler();
		setRequestBody(jv);
		perform();
		return _convertResponse!T();
	}
	/// ditto
	T performPost(T)(string str)
	{
		_checkNoHandler();
		setRequestBody(str);
		perform();
		return _convertResponse!T();
	}
	/// ditto
	T performPost(T)(immutable(ubyte)[] binary, string mime = "application/octet-stream")
	{
		_checkNoHandler();
		setRequestBody(binary, mime);
		perform();
		return _convertResponse!T();
	}
	
	/***************************************************************************
	 * ステータスコード。未実行の場合は0。
	 */
	uint statusCode() const @safe
	{
		return _response.code;
	}
	
	/***************************************************************************
	 * ステータスの説明
	 */
	string statusReason() const @safe
	{
		return _response.reason;
	}
	
	/***************************************************************************
	 * レスポンスヘッダの値を取得する
	 * 
	 * Params:
	 *      name = ヘッダ名。大文字小文字は区別しない。
	 * Returns:
	 *      ヘッダの値。存在しない場合は `null`
	 */
	string responseHeader(string name) const @safe
	{
		import std.uni : toLower;
		if (auto p = name.toLower() in _response.headers)
			return *p;
		return null;
	}
	
	/***************************************************************************
	 * すべてのレスポンスヘッダ。ヘッダ名は小文字。
	 */
	const(string[string]) responseHeaders() const @safe
	{
		return _response.headers;
	}
	
	/***************************************************************************
	 * レスポンスの本文
	 */
	immutable(ubyte)[] data() const @safe
	{
		return _response.content;
	}
}

// 受信の区切り位置に依存せず、行単位に分割する
private struct LineSplitter
{
	// SSEはCR単独も行の区切りとする
	bool splitOnCr;
	
private:
	ubyte[] _buffer;
	bool    _skipLf;
	
	bool _emit(scope HttpClient.LineHandler sink) @safe
	{
		const(ubyte)[] line = _buffer;
		_buffer = null;
		if (!splitOnCr && line.length > 0 && line[$ - 1] == '\r')
			line = line[0 .. $ - 1];
		return sink(cast(const(char)[])line);
	}
	
public:
	bool put(scope const(ubyte)[] data, scope HttpClient.LineHandler sink) @safe
	{
		foreach (b; data)
		{
			const skip = _skipLf && b == '\n';
			_skipLf = splitOnCr && b == '\r';
			if (skip)
				continue;
			if (b == '\n' || (splitOnCr && b == '\r'))
			{
				if (!_emit(sink))
					return false;
			}
			else
			{
				_buffer ~= b;
			}
		}
		return true;
	}
	
	// 改行のない最後の行を渡す
	bool flush(scope HttpClient.LineHandler sink) @safe
	{
		return _buffer.length == 0 || _emit(sink);
	}
}

// https://html.spec.whatwg.org/multipage/server-sent-events.html の解析規則
private struct EventParser
{
private:
	string _event;
	string _data;
	string _id;
	bool   _hasData;
	bool   _started;
	
public:
	bool put(scope const(char)[] line, scope HttpClient.ServerSentEventHandler sink) @safe
	{
		import std.algorithm : canFind, startsWith;
		import std.string : indexOf;
		if (!_started)
		{
			_started = true;
			if (line.startsWith("\uFEFF"))
				line = line["\uFEFF".length .. $];
		}
		if (line.length == 0)
		{
			auto ev = HttpClient.ServerSentEvent(_event.length > 0 ? _event : "message", _data, _id);
			const dispatch = _hasData;
			_event   = null;
			_data    = null;
			_hasData = false;
			return !dispatch || sink(ev);
		}
		const colon = line.indexOf(':');
		const field = colon < 0 ? line : line[0 .. colon];
		auto value = colon < 0 ? null : line[colon + 1 .. $];
		if (value.startsWith(" "))
			value = value[1 .. $];
		// コメント行はフィールド名が空になるため、どれにも一致しない
		switch (field)
		{
		case "event":
			_event = value.idup;
			break;
		case "data":
			if (_hasData)
				_data ~= "\n";
			_data ~= value;
			_hasData = true;
			break;
		case "id":
			if (!value.canFind('\0'))
				_id = value.idup;
			break;
		default:
			break;
		}
		return true;
	}
}

// 受信した本文を、ステータスに応じて受信ハンドラへ渡すか蓄積する
private final class StreamReceiver
{
private:
	HttpClient.ChunkHandler           _onChunk;
	HttpClient.LineHandler            _onLine;
	HttpClient.ServerSentEventHandler _onEvent;
	void delegate(in HttpClient.Response) @safe _onHead;
	LineSplitter      _splitter;
	EventParser       _parser;
	immutable(ubyte)[] _content;
	bool               _used;
	bool               _success;
	
	// 例外がlibcurlのCの関数を超えて伝播しないように、ここで捕捉して後で再送出する
	bool _guard(scope bool delegate() @safe dg) @trusted
	{
		try
		{
			if (!dg())
				aborted = true;
		}
		catch (Throwable t)
		{
			thrown  = t;
			aborted = true;
		}
		return !aborted;
	}
	
	bool _putLine(scope const(char)[] line) @safe
	{
		return _onLine !is null ? _onLine(line) : _parser.put(line, _onEvent);
	}
	
public:
	bool      aborted;
	Throwable thrown;
	size_t    streamedLength;
	
	// ハンドラへ渡さずに蓄積した本文(2xx以外)
	immutable(ubyte)[] content() const @safe
	{
		return _content;
	}
	
	this(HttpClient.ChunkHandler onChunk, HttpClient.LineHandler onLine,
		HttpClient.ServerSentEventHandler onEvent, void delegate(in HttpClient.Response) @safe onHead) @safe
	{
		_onChunk = onChunk;
		_onLine  = onLine;
		_onEvent = onEvent;
		_onHead  = onHead;
		_splitter.splitOnCr = onEvent !is null;
	}
	
	bool receive(in HttpClient.Response head, scope const(ubyte)[] chunk) @safe
	{
		if (aborted)
			return false;
		if (!_used)
		{
			_used    = true;
			_success = head.code >= 200 && head.code < 300;
			_onHead(head);
		}
		if (!_success)
		{
			_content ~= chunk;
			return true;
		}
		if (chunk.length == 0)
			return true;
		streamedLength += chunk.length;
		return _guard(()
		{
			return _onChunk !is null ? _onChunk(chunk) : _splitter.put(chunk, &_putLine);
		});
	}
	
	void complete(ref HttpClient.Response res) @safe
	{
		// `Request.receive` に対応しない派生クラスの本文は、ここでまとめて渡す
		if (!_used && res.content.length > 0)
			receive(res, res.content);
		// SSEは空行で確定していないイベントを破棄するため、最後の行を渡すのは行ハンドラのみ
		if (!aborted && _success && _onLine !is null)
			_guard(() => _splitter.flush(_onLine));
		res.content = _content;
	}
}

private string _methodName(HttpClient.Method method) @safe pure nothrow @nogc
{
	final switch (method)
	{
	case HttpClient.Method.get:
		return "GET";
	case HttpClient.Method.post:
		return "POST";
	}
}

private string _statusText(in HttpClient.Response res) @safe pure
{
	import std.conv : text;
	return text(res.code, " ", res.reason);
}

// URLの `user:password@` の部分をログに残さないために伏せる
private string _maskUrl(string url) @safe pure
{
	import std.string : indexOf, lastIndexOf;
	const schemePos = url.indexOf("://");
	const start = schemePos < 0 ? 0 : schemePos + 3;
	size_t end = start;
	while (end < url.length && url[end] != '/' && url[end] != '?' && url[end] != '#')
		++end;
	const atPos = url[start .. end].lastIndexOf('@');
	if (atPos < 0)
		return url;
	return url[0 .. start] ~ "***" ~ url[start + atPos .. $];
}

private string[string] _maskHeaders(in string[string] headers) @safe
{
	import std.uni : toLower;
	string[string] ret;
	foreach (name, value; headers)
	{
		switch (name.toLower())
		{
		case "authorization":
		case "proxy-authorization":
		case "cookie":
		case "set-cookie":
			ret[name] = "***";
			break;
		default:
			ret[name] = value;
			break;
		}
	}
	return ret;
}

private string _bodyText(string contentType, immutable(ubyte)[] content) @safe pure
{
	import std.algorithm : canFind, startsWith;
	import std.conv : text;
	import std.uni : toLower;
	const mime = contentType.toLower();
	if (mime.startsWith("text/") || mime.canFind("json") || mime.startsWith("application/x-www-form-urlencoded"))
		return cast(string)content;
	// バイナリはログを読めなくするため長さのみとする
	return text("(", content.length, " bytes)");
}

private struct UrlParts
{
	string scheme;
	string host;
	string path;
}

private UrlParts _splitUrl(string url) @safe pure
{
	import std.string : indexOf, lastIndexOf;
	import std.uni : toLower;
	UrlParts ret;
	const schemePos = url.indexOf("://");
	ret.scheme = schemePos < 0 ? "http" : url[0 .. schemePos].toLower();
	auto rest = schemePos < 0 ? url : url[schemePos + 3 .. $];
	size_t end = 0;
	while (end < rest.length && rest[end] != '/' && rest[end] != '?' && rest[end] != '#')
		++end;
	auto host = rest[0 .. end];
	host = host[host.lastIndexOf('@') + 1 .. $];
	if (host.length > 0 && host[0] == '[')
	{
		const close = host.indexOf(']');
		host = close < 0 ? host[1 .. $] : host[1 .. close];
	}
	else
	{
		const colon = host.indexOf(':');
		if (colon >= 0)
			host = host[0 .. colon];
	}
	ret.host = host.toLower();
	size_t pathEnd = end;
	while (pathEnd < rest.length && rest[pathEnd] != '?' && rest[pathEnd] != '#')
		++pathEnd;
	ret.path = pathEnd > end ? rest[end .. pathEnd] : "/";
	return ret;
}

private struct ParsedCookie
{
	string name;
	string value;
	string path;
	bool secure;
	bool expired;
	long expires = long.max;
}

// `Set-Cookie` の値を解析する。`Domain` 属性は扱わない。
private ParsedCookie _parseSetCookie(string line) @safe
{
	import std.algorithm : splitter;
	import std.array : replace;
	import std.conv : to;
	import std.datetime : Clock, parseRFC822DateTime;
	import std.string : indexOf, strip;
	import std.uni : toLower;
	ParsedCookie ret;
	const now = Clock.currTime.toUnixTime();
	bool first = true;
	bool hasMaxAge;
	foreach (part; line.splitter(';'))
	{
		const eq = part.indexOf('=');
		const key = (eq < 0 ? part : part[0 .. eq]).strip;
		const value = eq < 0 ? "" : part[eq + 1 .. $].strip;
		if (first)
		{
			if (eq < 0 || key.length == 0)
				return ParsedCookie.init;
			ret.name  = key;
			ret.value = value;
			first = false;
			continue;
		}
		try
		{
			switch (key.toLower())
			{
			case "path":
				ret.path = value;
				break;
			case "secure":
				ret.secure = true;
				break;
			case "max-age":
				const age = value.to!long;
				ret.expires = age <= 0 ? 0 : now + age;
				hasMaxAge = true;
				break;
			case "expires":
				// Max-AgeはExpiresより優先する
				if (!hasMaxAge)
					ret.expires = parseRFC822DateTime(value.replace("-", " ")).toUnixTime();
				break;
			default:
				break;
			}
		}
		catch (Exception e)
		{
			// 解釈できない属性は、ブラウザと同様に無視する
		}
	}
	ret.expired = ret.expires <= now;
	return ret;
}

// `std.net.curl` にないlibcurlのmultiインターフェースで、中断を確認しながら通信する
private struct CurlMulti()
{
private:
	import core.time : msecs;
	import etc.c.curl : CURL, CURLcode, CURLM, CURLMcode, CURLMsg, CurlM;
	import std.net.curl : Curl, CurlException;
	
	enum int waitMsecs = 50;
	
	static struct Api
	{
	extern (C):
		CURLM* function() curl_multi_init;
		CURLMcode function(CURLM*) curl_multi_cleanup;
		CURLMcode function(CURLM*, CURL*) curl_multi_add_handle;
		CURLMcode function(CURLM*, CURL*) curl_multi_remove_handle;
		CURLMcode function(CURLM*, int*) curl_multi_perform;
		CURLMcode function(CURLM*, void*, uint, int, int*) curl_multi_wait;
		CURLMsg* function(CURLM*, int*) curl_multi_info_read;
		const(char)* function(CURLcode) curl_easy_strerror;
	}
	
	Api    _api;
	CURLM* _multi;
	
	// 異なるlibcurlのハンドルを混在させないように、 `std.net.curl` と同じ順序で探す
	static void* _findLibrary() @system
	{
		version (Windows)
		{
			import core.sys.windows.winbase : GetModuleHandleA, GetProcAddress;
			if (GetProcAddress(GetModuleHandleA(null), "curl_global_init") !is null)
				return GetModuleHandleA(null);
			static immutable names = ["libcurl.dll", "curl.dll"];
			foreach (name; names)
			{
				if (auto lib = GetModuleHandleA(name.ptr))
					return lib;
			}
		}
		else
		{
			import core.sys.posix.dlfcn : dlclose, dlopen, dlsym, RTLD_LAZY;
			auto self = dlopen(null, RTLD_LAZY);
			if (dlsym(self, "curl_global_init") !is null)
				return self;
			dlclose(self);
			version (OSX)
			{
				static immutable names = ["libcurl.4.dylib"];
			}
			else
			{
				static immutable names = ["libcurl.so", "libcurl.so.4", "libcurl-gnutls.so.4",
					"libcurl-nss.so.4", "libcurl.so.3"];
			}
			foreach (name; names)
			{
				if (auto lib = dlopen(name.ptr, RTLD_LAZY))
					return lib;
			}
		}
		return null;
	}
	
	static void* _findSymbol(void* lib, const(char)* name) @system
	{
		version (Windows)
		{
			import core.sys.windows.winbase : GetProcAddress;
			return cast(void*)GetProcAddress(lib, name);
		}
		else
		{
			import core.sys.posix.dlfcn : dlsym;
			return dlsym(lib, name);
		}
	}
	
	// `Curl` はハンドルを公開していないため、フィールドから直接取得する
	static CURL* _easyHandle(ref Curl curl) @system
	{
		import std.meta : staticIndexOf;
		import std.traits : FieldNameTuple;
		enum index = staticIndexOf!("handle", FieldNameTuple!Curl);
		static assert(index >= 0 && is(typeof(Curl.tupleof[index]) == CURL*),
			"std.net.curl.Curl has no accessible handle.");
		return curl.tupleof[index];
	}
	
	static void _check(CURLMcode code) @safe
	{
		import std.conv : text;
		enforce!CurlException(code == CurlM.ok, text("Failed to perform the request: curl multi error ", code));
	}
	
public:
	@disable this(this);
	
	~this() @trusted
	{
		if (_multi !is null)
			_api.curl_multi_cleanup(_multi);
	}
	
	// `std.net.curl` がlibcurlを読み込んだ後に呼び出すこと
	void initialize() @system
	{
		auto lib = _findLibrary();
		enforce!CurlException(lib !is null, "Failed to find libcurl.");
		foreach (i, F; typeof(Api.tupleof))
		{
			enum name = __traits(identifier, Api.tupleof[i]);
			auto symbol = _findSymbol(lib, name);
			enforce!CurlException(symbol !is null, "Couldn't load " ~ name ~ " from libcurl.");
			_api.tupleof[i] = cast(F)symbol;
		}
		_multi = _api.curl_multi_init();
		enforce!CurlException(_multi !is null, "Failed to initialize the curl multi handle.");
	}
	
	// 通信の結果を返す。中断の指示があれば `HttpCancelledException` を投げる
	CURLcode perform(ref Curl curl, scope bool delegate() @safe isCancelled) @system
	{
		import core.thread : Thread;
		auto easy = _easyHandle(curl);
		_check(_api.curl_multi_add_handle(_multi, easy));
		scope (exit)
			_api.curl_multi_remove_handle(_multi, easy);
		while (true)
		{
			int running;
			_check(_api.curl_multi_perform(_multi, &running));
			if (running == 0)
				break;
			if (isCancelled())
				throw new HttpCancelledException;
			int count;
			_check(_api.curl_multi_wait(_multi, null, 0, waitMsecs, &count));
			// 名前解決中など、待つ対象のソケットがなければ直ちに戻ることがある
			if (count == 0)
				Thread.sleep(1.msecs);
		}
		int remaining;
		auto msg = _api.curl_multi_info_read(_multi, &remaining);
		enforce!CurlException(msg !is null, "Failed to get the result of the request.");
		return msg.data.result;
	}
	
	string errorText(CURLcode code) @system
	{
		import std.string : fromStringz;
		return _api.curl_easy_strerror(code).fromStringz.idup;
	}
}

/*******************************************************************************
 * `std.net.curl` を使用するHTTPクライアント
 * 
 * 1インスタンスで1つのハンドルを使い回し、接続とCookieを引き継ぐ。
 * 値が空のリクエストヘッダは送信しない。
 * テンプレートのため、インスタンス化しない限り `std.net.curl` を使用しない。
 * 生成には `createHttpClientCurl` または `createHttpClient` を使用できる。
 * 
 * Attention:
 *      実行には libcurl が必要。libcurl のライセンスに注意すること。
 */
class HttpClientCurl(): HttpClient
{
private:
	import core.time : dur;
	import std.net.curl : HTTP, CurlOption, CurlException, CurlTimeoutException;
	
	// Phobosの既定値は非公開のため、同じ値を定義する
	enum uint defaultMaxRedirects = 10;
	enum Duration defaultDataTimeout = dur!"minutes"(2);
	// Windowsではlongが32bitのため、libcurlに渡せるミリ秒の最大値に合わせる
	enum Duration maxCurlDuration = dur!"msecs"(int.max);
	
	static Duration _curlDuration(Duration d) @safe
	{
		return d > maxCurlDuration ? maxCurlDuration : d;
	}
	
	// 無通信の上限は秒単位のため、切り上げる
	static Duration _curlDataDuration(Duration d) @safe
	{
		return dur!"seconds"((_curlDuration(d).total!"msecs" + 999) / 1000);
	}
	
	HTTP _http;
	// 接続を再利用できるように、実行をまたいで保持する
	CurlMulti!() _multi;
	bool _userAgentChanged;
	// 反映済みの値は、未設定に戻されたときに既定へ戻す
	bool _operationTimeoutApplied;
	bool _connectTimeoutApplied;
	bool _dataTimeoutApplied;
	
protected:
	override Response performImpl(Request req) @trusted
	{
		import std.algorithm : sort;
		import std.array : appender, array, replace;
		import std.conv : text;
		import std.functional : toDelegate;
		import std.uni : icmp;
		import etc.c.curl : CurlError;
		
		Response res;
		auto content = appender!(immutable(ubyte)[])();
		// 残ったコールバックがクライアントを参照し続けると、GCで破棄されないため解除する
		scope (exit)
		{
			// `null` では、渡された `HTTP` を後で直接使用したときに異常終了するため、代わりに設定する
			// ラムダはコンテキストとしてクライアントを参照することがあるため、static関数とする
			static size_t _discard(ubyte[] dat) @safe
			{
				return dat.length;
			}
			_http.onReceive           = toDelegate(&_discard);
			_http.onReceiveHeader     = null;
			_http.onReceiveStatusLine = null;
		}
		_http.url = req.url;
		_http.onReceiveStatusLine = (HTTP.StatusLine status)
		{
			// リダイレクトなどで複数回呼ばれるため、以前のヘッダは破棄する
			res.code    = status.code;
			res.reason  = status.reason.idup;
			res.headers = null;
		};
		_http.onReceiveHeader = (in char[] key, in char[] value)
		{
			const name = key.idup;
			if (icmp(name, "Set-Cookie") == 0)
				res.setCookies ~= value.idup;
			if (auto p = name in res.headers)
			{
				*p ~= ", " ~ value.idup;
			}
			else
			{
				res.headers[name] = value.idup;
			}
		};
		_http.onReceive = (ubyte[] dat)
		{
			if (req.receive is null)
			{
				content.put(dat.idup);
				return dat.length;
			}
			// 受け取った長さより小さい値を返すと、libcurlは通信を中断する
			return req.receive(res, dat) ? dat.length : 0;
		};
		
		// ハンドルを使い回すため、前回のヘッダを消去してから設定する
		_http.clearRequestHeaders();
		if (_userAgentChanged && req.header("User-Agent") is null)
		{
			// User-Agentは clearRequestHeaders では消去されない
			_http.setUserAgent(HTTP.defaultUserAgent);
			_userAgentChanged = false;
		}
		foreach (name; req.headers.keys.sort().array)
		{
			// POSTのContent-Typeは setPostData が追加するため、重複させない
			if (req.method == Method.post && icmp(name, "Content-Type") == 0)
				continue;
			if (icmp(name, "User-Agent") == 0)
				_userAgentChanged = true;
			_http.addRequestHeader(name, req.headers[name]);
		}
		
		if (req.proxySpecified)
		{
			if (req.proxyUrl !is null)
			{
				_http.proxy = req.proxyUrl;
			}
			else
			{
				_http.handle.clear(CurlOption.proxy);
			}
			if (req.proxyUser !is null)
			{
				// libcurlはURLエンコードされた値として解釈するため、`%` を先に変換する
				_http.setProxyAuthentication(req.proxyUser.replace("%", "%25"), req.proxyPassword.replace("%", "%25"));
			}
			else
			{
				_http.handle.clear(CurlOption.proxyuserpwd);
			}
		}
		if (req.redirectSpecified)
			_http.maxRedirects = req.redirect ? defaultMaxRedirects : uint.max;
		if (req.operationTimeout != Duration.max)
		{
			_http.operationTimeout = _curlDuration(req.operationTimeout);
			_operationTimeoutApplied = true;
		}
		else if (_operationTimeoutApplied)
		{
			_http.operationTimeout = Duration.zero;
			_operationTimeoutApplied = false;
		}
		if (req.connectTimeout != Duration.max)
		{
			_http.connectTimeout = _curlDuration(req.connectTimeout);
			_connectTimeoutApplied = true;
		}
		else if (_connectTimeoutApplied)
		{
			_http.connectTimeout = Duration.zero;
			_connectTimeoutApplied = false;
		}
		if (req.dataTimeout != Duration.max)
		{
			_http.dataTimeout = _curlDataDuration(req.dataTimeout);
			_dataTimeoutApplied = true;
		}
		else if (_dataTimeoutApplied)
		{
			_http.dataTimeout = defaultDataTimeout;
			_dataTimeoutApplied = false;
		}
		
		if (req.clearCookies)
			_http.clearAllCookies();
		foreach (cookie; req.newCookies)
			_http.handle.set(CurlOption.cookielist, _netscapeCookie(cookie));
		
		CurlOption methodOption;
		final switch (req.method)
		{
		case Method.get:
			methodOption = CurlOption.httpget;
			break;
		case Method.post:
			methodOption = CurlOption.post;
			// ポインタがnullだとlibcurlが標準入力から本文を読むため、空でも有効なポインタを渡す
			static immutable ubyte[1] emptyBuffer = [0];
			auto postData = req.content.length > 0 ? req.content : emptyBuffer[0 .. 0];
			// 値が空のContent-Typeを指定すると、libcurlはヘッダを送信しない
			_http.setPostData(postData, req.header("Content-Type"));
			break;
		}
		_http.handle.set(methodOption, 1L);
		scope (exit)
			_http.handle.clear(methodOption);
		if (req.receive is null)
		{
			const code = _multi.perform(_http.handle, &cancelRequested);
			if (code == CurlError.operation_timedout)
				throw new CurlTimeoutException(_multi.errorText(code));
			if (code != CurlError.ok)
				throw new CurlException(_multi.errorText(code));
		}
		else
		{
			bool aborted;
			auto receive = req.receive;
			req.receive = (in Response head, scope const(ubyte)[] chunk)
			{
				aborted = !receive(head, chunk);
				return !aborted;
			};
			const code = _multi.perform(_http.handle, &cancelRequested);
			// 受信ハンドラによる中断も libcurl はエラーとするため区別する
			// タイムアウトの例外の型は、受信ハンドラがない場合と合わせる
			if (code == CurlError.operation_timedout && !aborted)
				throw new CurlTimeoutException(text("Timed out while receiving the response: curl error ", code));
			if (code != CurlError.ok && !aborted)
				throw new CurlException(text("Failed to receive the response: curl error ", code));
		}
		res.content = content.data;
		return res;
	}
	
public:
	/***************************************************************************
	 * 新しいハンドルで生成する
	 */
	this() @trusted
	{
		this(HTTP());
	}
	
	/***************************************************************************
	 * 指定したハンドルを使用して生成する
	 * 
	 * リクエストヘッダ、コールバック、メソッド、本文はクライアントが上書きする。
	 * プロキシ、リダイレクト、タイムアウトは、 `setProxy` 、 `setRedirect` 、 `setTimeout` で指定した場合のみ上書きする。
	 */
	this(HTTP inst) @trusted
	{
		_http = inst;
		// 空のファイル名を指定すると、ファイルを使わずにCookieの管理が有効になる
		_http.handle.set(CurlOption.cookiefile, "");
		_multi.initialize();
	}
}

// libcurlに登録するためのNetscape形式の行
private string _netscapeCookie(in HttpClient.Cookie cookie) @safe pure
{
	import std.array : join;
	return [cookie.domain, cookie.includeSubdomains ? "TRUE" : "FALSE", "/", "FALSE", "0",
		cookie.name, cookie.value].join("\t");
}

private template CurlHttp()
{
	import std.net.curl : HTTP;
	alias CurlHttp = HTTP;
}

/*******************************************************************************
 * `HttpClientCurl` を生成する
 * 
 * Params:
 *      inst = 使用する `std.net.curl.HTTP`。タイムアウトなどを事前に設定できる。
 *      url  = 接続先のURL
 */
auto createHttpClient()(CurlHttp!() inst)
{
	return new HttpClientCurl!()(inst);
}

/// ditto
auto createHttpClientCurl()()
{
	return new HttpClientCurl!();
}

/// ditto
auto createHttpClientCurl()(string url)
{
	auto ret = createHttpClientCurl();
	ret.url = url;
	return ret;
}

/*******************************************************************************
 * テスト用のダミーHTTPクライアント
 * 
 * 通信は行わず、登録した応答を登録順に返す。リダイレクトは追従しない。
 * 
 * Cookieは簡易的に管理し、 `Set-Cookie` の `Domain` 属性は扱わない。
 * 応答のヘッダに複数の `Set-Cookie` を指定する場合は、値を改行で区切る。
 */
class HttpClientDummy: HttpClient
{
private:
	DummyResponse[] _responses;
	Request[]  _requests;
	DummyCookie[] _cookies;
	
	static struct DummyResponse
	{
		Response response;
		immutable(ubyte)[][] chunks;
		bool timeout;
	}
	
	static struct DummyCookie
	{
		string name;
		string value;
		string domain;
		bool includeSubdomains;
		string path;
		bool secure;
		long expires = long.max;
	}
	
	void _putCookie(DummyCookie cookie) @safe
	{
		import std.algorithm : remove;
		_cookies = _cookies.remove!(a => a.name == cookie.name && a.domain == cookie.domain && a.path == cookie.path);
		_cookies ~= cookie;
	}
	
	string _cookieHeader(string url) @safe
	{
		import std.algorithm : endsWith, map, sort, startsWith;
		import std.array : join;
		import std.datetime : Clock;
		const parts = _splitUrl(url);
		const now = Clock.currTime.toUnixTime();
		string[] ret;
		foreach (c; _cookies)
		{
			const domainMatch = parts.host == c.domain
				|| (c.includeSubdomains && parts.host.endsWith("." ~ c.domain));
			const pathMatch = parts.path == c.path || (parts.path.startsWith(c.path)
				&& (c.path.endsWith("/") || parts.path[c.path.length] == '/'));
			if (domainMatch && pathMatch && c.expires > now && (!c.secure || parts.scheme == "https"))
				ret ~= c.name ~ "=" ~ c.value;
		}
		return ret.length == 0 ? null : ret.sort().release.join("; ");
	}
	
	static Response _createResponse(immutable(ubyte)[] content, string[string] headers,
		uint code, string reason) @safe
	{
		string[string] dupHeaders;
		foreach (name, value; headers)
			dupHeaders[name] = value;
		return Response(code, reason, dupHeaders, content);
	}
	
	static bool _hasContentType(in string[string] headers) @safe
	{
		import std.uni : icmp;
		foreach (name, value; headers)
		{
			if (icmp(name, "Content-Type") == 0)
				return true;
		}
		return false;
	}
	
	static DummyResponse _parseRecord(JSONValue record) @trusted
	{
		import std.base64 : Base64;
		import std.string : representation;
		enforce(record.type == JSONType.object, "Dummy response record must be an object.");
		foreach (key, value; record.object)
		{
			switch (key)
			{
			case "code":
			case "reason":
			case "headers":
			case "mimeType":
			case "body":
			case "bodyBase64":
			case "timeout":
				break;
			default:
				throw new Exception("Unknown key in dummy response record: " ~ key);
			}
		}
		enforce("body" !in record || "bodyBase64" !in record, "Both body and bodyBase64 are specified.");
		
		auto res = Response(200, "OK");
		if (auto p = "code" in record)
		{
			const code = p.type == JSONType.uinteger ? cast(long)p.uinteger : p.integer;
			enforce(code >= 100 && code <= 599, "Invalid status code in dummy response record.");
			res.code = cast(uint)code;
		}
		if (auto p = "reason" in record)
			res.reason = p.str;
		if (auto p = "headers" in record)
		{
			foreach (name, value; p.object)
				res.headers[name] = value.str;
		}
		string mimeType;
		if (auto p = "mimeType" in record)
			mimeType = p.str;
		if (auto p = "body" in record)
		{
			if (p.type == JSONType.string)
			{
				res.content = p.str.representation;
			}
			else
			{
				res.content = p.toString(JSONOptions.doNotEscapeSlashes).representation;
				if (mimeType is null)
					mimeType = "application/json";
			}
		}
		if (auto p = "bodyBase64" in record)
			res.content = Base64.decode(p.str).idup;
		if (mimeType !is null && !_hasContentType(res.headers))
			res.headers["Content-Type"] = mimeType;
		bool timeout;
		if (auto p = "timeout" in record)
		{
			enforce(p.type == JSONType.true_ || p.type == JSONType.false_,
				"timeout must be a boolean in dummy response record.");
			timeout = p.type == JSONType.true_;
		}
		return DummyResponse(res, null, timeout);
	}
	
protected:
	override Response performImpl(Request req) @safe
	{
		import std.algorithm : startsWith;
		import std.array : join, split;
		import std.net.curl : CurlTimeoutException;
		import std.string : lastIndexOf;
		import std.uni : icmp;
		if (req.clearCookies)
			_cookies = null;
		foreach (c; req.newCookies)
			_putCookie(DummyCookie(c.name, c.value, c.domain, c.includeSubdomains, "/"));
		const cookieHeader = _cookieHeader(req.url);
		if (cookieHeader !is null && req.header("Cookie") is null)
		{
			req.headers = req.headers.dup;
			req.headers["Cookie"] = cookieHeader;
		}
		auto record = req;
		record.receive = null;
		_requests ~= record;
		// 応答の不足はテストの誤りなので、空の応答を返さず失敗させる
		enforce(_responses.length > 0, "No dummy response is left.");
		auto res = _responses[0].response;
		auto chunks = _responses[0].chunks;
		const timeout = _responses[0].timeout;
		_responses = _responses[1 .. $];
		
		const parts = _splitUrl(req.url);
		const slash = parts.path.lastIndexOf('/');
		const defaultPath = slash <= 0 ? "/" : parts.path[0 .. slash];
		res.headers = res.headers.dup;
		foreach (name; res.headers.keys)
		{
			if (icmp(name, "Set-Cookie") != 0)
				continue;
			// 改行で区切った値は、複数のSet-Cookieヘッダとして扱う
			auto lines = res.headers[name].split("\n");
			res.headers[name] = lines.join(", ");
			foreach (line; lines)
			{
				const c = _parseSetCookie(line);
				if (c.name is null)
					continue;
				const path = c.path.startsWith("/") ? c.path : defaultPath;
				_putCookie(DummyCookie(c.name, c.value, parts.host, false, path, c.secure, c.expires));
				res.setCookies ~= line;
			}
		}
		bool aborted;
		if (req.receive !is null)
		{
			foreach (chunk; chunks.length > 0 ? chunks : [res.content])
			{
				if (chunk.length > 0 && !req.receive(res, chunk))
				{
					aborted = true;
					break;
				}
			}
			res.content = null;
		}
		// 受信ハンドラが先に中断した場合は、超過する前に通信を終えている
		if (timeout && !aborted)
			throw new CurlTimeoutException("Timed out (dummy response).");
		return res;
	}
	
public:
	/***************************************************************************
	 * 応答を登録する
	 * 
	 * Params:
	 *      content = 本文。`JSONValue` の場合、Content-Typeの指定がなければ `application/json` とする。
	 *      headers = レスポンスヘッダ
	 *      code    = ステータスコード
	 *      reason  = ステータスの説明
	 *      timeout = `true` の場合、 `content` を受信したところでタイムアウトする。
	 *                `perform` は `std.net.curl.CurlTimeoutException` を投げる。
	 *                受信ハンドラがあれば `content` を渡してから投げ、なければ `content` は捨てる。
	 *                `content` が空なら、接続できずにタイムアウトした状況になる。
	 *                受信ハンドラが先に中断した場合はタイムアウトしない。
	 *                `setTimeout` の値とは連動せず、時間の経過も再現しない。
	 */
	void addDummyResponse(string content, string[string] headers = null,
		uint code = 200, string reason = "OK", bool timeout = false) @safe
	{
		import std.string : representation;
		_responses ~= DummyResponse(_createResponse(content.representation, headers, code, reason), null, timeout);
	}
	/// ditto
	void addDummyResponse(immutable(ubyte)[] content, string[string] headers = null,
		uint code = 200, string reason = "OK", bool timeout = false) @safe
	{
		_responses ~= DummyResponse(_createResponse(content, headers, code, reason), null, timeout);
	}
	/// ditto
	void addDummyResponse(JSONValue content, string[string] headers = null,
		uint code = 200, string reason = "OK", bool timeout = false) @safe
	{
		import std.string : representation;
		auto str = (() @trusted => content.toString(JSONOptions.doNotEscapeSlashes))();
		auto res = _createResponse(str.representation, headers, code, reason);
		if (!_hasContentType(res.headers))
			res.headers["Content-Type"] = "application/json";
		_responses ~= DummyResponse(res, null, timeout);
	}
	
	/***************************************************************************
	 * 分割して受信する応答を登録する
	 * 
	 * 受信ハンドラには `chunks` を1要素ずつ処理して渡す。
	 * ハンドラがない場合は、連結した本文を応答とする。
	 * 
	 * Params:
	 *      chunks  = 本文の断片
	 *      headers = レスポンスヘッダ
	 *      code    = ステータスコード
	 *      reason  = ステータスの説明
	 *      timeout = `true` の場合、 `chunks` を受信したところでタイムアウトする。
	 *                詳細は `addDummyResponse` を参照
	 */
	void addDummyStreamResponse(string[] chunks, string[string] headers = null,
		uint code = 200, string reason = "OK", bool timeout = false) @safe
	{
		import std.string : representation;
		immutable(ubyte)[] content;
		immutable(ubyte)[][] parts;
		foreach (chunk; chunks)
		{
			parts   ~= chunk.representation;
			content ~= chunk.representation;
		}
		_responses ~= DummyResponse(_createResponse(content, headers, code, reason), parts, timeout);
	}
	
	/***************************************************************************
	 * JSONのレコードから応答をまとめて登録する
	 * 
	 * 各レコードは次のキーを持つオブジェクトで、すべて省略できる。
	 * - `code` : ステータスコード(既定値200)
	 * - `reason` : ステータスの説明(既定値 `OK`)
	 * - `headers` : レスポンスヘッダ(文字列を値に持つオブジェクト)
	 * - `mimeType` : Content-Type。`headers` の指定を優先する。
	 * - `body` : 本文。文字列はそのまま、それ以外の値はJSONにして返す。
	 * - `bodyBase64` : Base64で表したバイナリの本文。`body` とは併用できない。
	 * - `timeout` : `true` の場合、本文を受信したところでタイムアウトする。詳細は `addDummyResponse` を参照
	 * 
	 * Throws:
	 *      不正なレコードがある場合は例外。その場合は1件も登録しない。
	 */
	void addDummyResponseRecords(JSONValue[] records) @safe
	{
		DummyResponse[] parsed;
		foreach (i; 0 .. records.length)
			parsed ~= _parseRecord(records[i]);
		_responses ~= parsed;
	}
	
	///
	@safe unittest
	{
		auto client = new HttpClientDummy;
		client.addDummyResponse("test", ["Content-Type": "text/plain"]);
		client.url = "http://10.1.2.3:8080/v1";
		assert(client.performGet!string() == "test");
		assert(client.responseHeader("content-type") == "text/plain");
		assert(client.getRequests.length == 1);
	}
	
	/***************************************************************************
	 * 実行されたリクエストの一覧
	 */
	const(Request)[] getRequests() const @safe
	{
		return _requests;
	}
}

/*******************************************************************************
 * テスト用のHTTPサーバー
 * 
 * `127.0.0.1` の空きポートで待ち受け、登録した応答を順に返す。
 * 応答が未登録の場合は500を返す。keep-aliveに対応し、chunked形式のリクエストには対応しない。
 * 使用後は `close` を呼ぶこと。生成には `createHttpMockServer` を使用できる。
 */
class HttpMockServer()
{
private:
	import core.sync.mutex : Mutex;
	import core.thread : Thread;
	import std.socket : Socket, TcpSocket;
	
public:
	/***************************************************************************
	 * 受信したリクエスト
	 */
	static struct Record
	{
		/// HTTPメソッド
		string method;
		/// リクエストの対象。プロキシとして受けた場合はURL全体。
		string path;
		/// ヘッダ
		string[string] headers;
		/// 本文
		immutable(ubyte)[] content;
		/// 接続の通し番号。同じ値は接続が再利用されたことを示す。
		size_t connection;
		
		/// 名前の大文字小文字を区別せずにヘッダの値を取得する
		string header(string name) const @safe
		{
			import std.uni : icmp;
			foreach (key, value; headers)
			{
				if (icmp(key, name) == 0)
					return value;
			}
			return null;
		}
	}
	
private:
	static struct Client
	{
		Socket socket;
		ubyte[] buffer;
		size_t id;
		bool continued;
	}
	
	TcpSocket            _listener;
	Thread               _thread;
	Mutex                _mutex;
	immutable(ubyte)[][] _responses;
	Record[]             _requests;
	string               _url;
	shared bool          _stop;
	
	static immutable(ubyte)[] _buildResponse(immutable(ubyte)[] content, string[string] headers,
		uint code, string reason) @safe
	{
		import std.algorithm : canFind, splitter;
		import std.conv : text;
		import std.string : representation;
		enforce(!reason.canFind('\r') && !reason.canFind('\n'), "Invalid reason phrase.");
		string head = text("HTTP/1.1 ", code, " ", reason, "\r\n");
		foreach (name, value; headers)
		{
			enforce(!name.canFind('\r') && !name.canFind('\n') && !value.canFind('\r'), "Invalid header.");
			foreach (line; value.splitter('\n'))
				head ~= name ~ ": " ~ line ~ "\r\n";
		}
		head ~= text("Content-Length: ", content.length, "\r\n\r\n");
		return head.representation ~ content;
	}
	
	static void _send(Socket sock, const(ubyte)[] data) @trusted
	{
		while (data.length > 0)
		{
			const len = sock.send(data);
			if (len <= 0)
				return;
			data = data[len .. $];
		}
	}
	
	// 受信済みのリクエストをすべて処理する。接続を閉じる場合は `false`
	bool _process(ref Client client) @trusted
	{
		import std.conv : to;
		import std.string : indexOf, representation, split, splitLines, strip;
		import std.uni : icmp;
		while (true)
		{
			const headerEnd = (cast(const(char)[])client.buffer).indexOf("\r\n\r\n");
			if (headerEnd < 0)
				return true;
			auto lines = (cast(const(char)[])client.buffer[0 .. headerEnd]).idup.splitLines;
			const requestLine = lines.length > 0 ? lines[0].split(" ") : null;
			if (requestLine.length < 3)
				return false;
			Record record;
			record.method     = requestLine[0];
			record.path       = requestLine[1];
			record.connection = client.id;
			foreach (line; lines[1 .. $])
			{
				const colon = line.indexOf(':');
				if (colon > 0)
					record.headers[line[0 .. colon]] = line[colon + 1 .. $].strip;
			}
			const lengthText = record.header("Content-Length");
			const length = lengthText is null ? 0 : lengthText.to!size_t;
			const bodyStart = headerEnd + 4;
			if (client.buffer.length - bodyStart < length)
			{
				if (!client.continued && icmp(record.header("Expect"), "100-continue") == 0)
				{
					_send(client.socket, "HTTP/1.1 100 Continue\r\n\r\n".representation);
					client.continued = true;
				}
				return true;
			}
			record.content = client.buffer[bodyStart .. bodyStart + length].idup;
			client.buffer = client.buffer[bodyStart + length .. $];
			client.continued = false;
			
			immutable(ubyte)[] response;
			synchronized (_mutex)
			{
				_requests ~= record;
				if (_responses.length > 0)
				{
					response = _responses[0];
					_responses = _responses[1 .. $];
				}
			}
			if (response is null)
				response = _buildResponse(null, null, 500, "No Mock Response");
			_send(client.socket, response);
			if (icmp(record.header("Connection"), "close") == 0)
				return false;
		}
	}
	
	void _run() @trusted
	{
		import core.atomic : atomicLoad;
		import core.time : msecs;
		import std.socket : SocketSet;
		auto readSet = new SocketSet;
		Client[] clients;
		size_t connections;
		scope (exit)
		{
			foreach (ref c; clients)
				c.socket.close();
		}
		while (!atomicLoad(_stop))
		{
			readSet.reset();
			readSet.add(_listener);
			foreach (ref c; clients)
				readSet.add(c.socket);
			// 停止の指示を確認できるように、短い時間で区切って待つ
			if (Socket.select(readSet, null, null, 20.msecs) <= 0)
				continue;
			Client[] alive;
			foreach (ref c; clients)
			{
				bool keep = true;
				if (readSet.isSet(c.socket))
				{
					ubyte[4096] buf;
					const len = c.socket.receive(buf[]);
					keep = len > 0;
					if (keep)
					{
						c.buffer ~= buf[0 .. len];
						// 不正なリクエストは接続を閉じ、サーバーは継続する
						try
							keep = _process(c);
						catch (Exception e)
							keep = false;
					}
				}
				if (keep)
				{
					alive ~= c;
				}
				else
				{
					c.socket.close();
				}
			}
			clients = alive;
			if (readSet.isSet(_listener))
				clients ~= Client(_listener.accept(), null, connections++);
		}
	}
	
public:
	/***************************************************************************
	 * 待ち受けを開始する
	 */
	this() @trusted
	{
		import std.socket : InternetAddress;
		_mutex = new Mutex;
		_listener = new TcpSocket;
		_listener.bind(new InternetAddress("127.0.0.1", InternetAddress.PORT_ANY));
		_listener.listen(8);
		_url = "http://127.0.0.1:" ~ _listener.localAddress.toPortString();
		_thread = new Thread(&_run);
		_thread.isDaemon = true;
		_thread.start();
	}
	
	/***************************************************************************
	 * 接続先のURL。末尾の `/` はない。
	 */
	string url() const @safe
	{
		return _url;
	}
	
	/***************************************************************************
	 * 応答を登録する
	 * 
	 * ヘッダの値を改行で区切ると、同名のヘッダを複数出力する。
	 */
	void addResponse(immutable(ubyte)[] content, string[string] headers = null,
		uint code = 200, string reason = "OK") @trusted
	{
		auto response = _buildResponse(content, headers, code, reason);
		synchronized (_mutex)
			_responses ~= response;
	}
	/// ditto
	void addResponse(string content, string[string] headers = null,
		uint code = 200, string reason = "OK") @safe
	{
		import std.string : representation;
		addResponse(content.representation, headers, code, reason);
	}
	
	/***************************************************************************
	 * chunked転送の応答を登録する。ステータスは200。
	 * 
	 * Params:
	 *      chunks   = 本文の断片。空の要素は送らない。
	 *      headers  = レスポンスヘッダ
	 *      complete = `false` の場合は終端を送らずに接続を保つ。
	 *                 受信の途中で処理されることの確認に使用する。
	 */
	void addStreamResponse(string[] chunks, string[string] headers = null, bool complete = true) @trusted
	{
		import std.format : format;
		import std.string : representation;
		string response = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n";
		foreach (name, value; headers)
		{
			HttpClient._checkHeaderText(name);
			HttpClient._checkHeaderText(value);
			response ~= name ~ ": " ~ value ~ "\r\n";
		}
		response ~= "\r\n";
		foreach (chunk; chunks)
		{
			if (chunk.length > 0)
				response ~= format!"%x\r\n%s\r\n"(chunk.length, chunk);
		}
		if (complete)
			response ~= "0\r\n\r\n";
		synchronized (_mutex)
			_responses ~= response.representation;
	}
	
	/***************************************************************************
	 * 受信したリクエストの一覧
	 */
	Record[] getRequests() @trusted
	{
		synchronized (_mutex)
			return _requests.dup;
	}
	
	/***************************************************************************
	 * サーバーを停止する。複数回呼んでもよい。
	 */
	void close() @trusted
	{
		import core.atomic : atomicStore;
		if (_thread is null)
			return;
		atomicStore(_stop, true);
		_thread.join();
		_thread = null;
		_listener.close();
	}
}

/*******************************************************************************
 * `HttpMockServer` を生成して待ち受けを開始する
 */
auto createHttpMockServer()()
{
	return new HttpMockServer!();
}

// 指定した使い方でのGETとPOST
@safe unittest
{
	import std.string : representation;
	auto client = new HttpClientDummy;
	client.addDummyResponse("test");
	client.addDummyResponse("test2", ["Content-Type": "plain/text"]);
	client.url = "http://10.1.2.3:8080/v1";
	client.setAuthorize("testuser", "password");
	client.setProxy("http://127.0.0.1:8080", "user", "password");
	client.setRequestHeader("XXX-Application-Data", "Hogehoge");
	client.perform();
	assert(client.statusCode == 200);
	assert(client.statusReason == "OK");
	assert(client.responseHeader("Content-Type") is null);
	assert(client.data == "test".representation);
	
	client.setRequestBody("body");
	assert(client.method == HttpClient.Method.post);
	client.perform();
	assert(client.responseHeader("CONTENT-TYPE") == "plain/text");
	assert("content-type" in client.responseHeaders);
	assert(client.data == "test2".representation);
	
	auto reqs = client.getRequests;
	assert(reqs.length == 2);
	assert(reqs[0].url == "http://10.1.2.3:8080/v1");
	assert(reqs[0].method == HttpClient.Method.get);
	assert(reqs[0].header("authorization") == "Basic dGVzdHVzZXI6cGFzc3dvcmQ=");
	assert(reqs[0].header("xxx-application-data") == "Hogehoge");
	assert(reqs[0].header("Content-Type") is null);
	assert(reqs[0].content.length == 0);
	assert(reqs[0].proxyUrl == "http://127.0.0.1:8080");
	assert(reqs[0].proxyUser == "user");
	assert(reqs[0].proxyPassword == "password");
	assert(reqs[1].method == HttpClient.Method.post);
	assert(reqs[1].header("Content-Type") == "text/plain; charset=utf-8");
	assert(reqs[1].content == "body".representation);
}

// 本文の種類、ヘッダの優先順位、GETへ戻した場合
@safe unittest
{
	import std.string : representation;
	auto client = new HttpClientDummy;
	foreach (i; 0 .. 4)
		client.addDummyResponse("");
	client.url = "http://localhost/";
	
	JSONValue jv;
	jv["path"] = "a/b";
	client.setRequestBody(jv);
	client.perform();
	
	immutable(ubyte)[] bin = [0, 1, 2];
	client.setRequestBody(bin);
	client.perform();
	
	client.setAuthorize("user", "password");
	client.setBearer("token");
	client.setRequestBody(bin, "image/png");
	client.setRequestHeader("content-type", "a/b");
	client.setRequestHeader("Content-Type", "image/x-custom");
	client.perform();
	
	client.method = HttpClient.Method.get;
	client.setRequestHeader("authorization", "Custom abc");
	client.perform();
	
	auto reqs = client.getRequests;
	assert(reqs[0].header("Content-Type") == "application/json");
	assert(reqs[0].content == `{"path":"a/b"}`.representation);
	assert(reqs[1].header("Content-Type") == "application/octet-stream");
	assert(reqs[1].content == bin);
	assert(reqs[2].header("Authorization") == "Bearer token");
	assert(reqs[2].header("Content-Type") == "image/x-custom");
	assert(reqs[2].headers.length == 2);
	assert(reqs[3].header("Authorization") == "Custom abc");
	assert(reqs[3].content.length == 0);
}

// 改行を含むヘッダ、URL未設定、応答の不足
@safe unittest
{
	import std.exception : assertThrown;
	auto client = new HttpClientDummy;
	assertThrown(client.setRequestHeader("X-A", "a\r\nX-B: b"));
	assertThrown(client.setRequestHeader("X-A\n", "a"));
	assertThrown(client.setBearer("a\nb"));
	assertThrown(client.setRequestBody(null, "a\rb"));
	assertThrown(client.perform());
	assert(client.getRequests.length == 0);
	
	client.url = "http://localhost/";
	assertThrown(client.perform());
	assert(client.getRequests.length == 1);
	assert(client.statusCode == 0);
}

// 使い回すための初期化
@safe unittest
{
	auto client = new HttpClientDummy;
	client.addDummyResponse("a", ["X-A": "1", "x-a": "2"]);
	client.addDummyResponse("b");
	client.addDummyResponse("c");
	client.url = "http://localhost/a";
	client.setBearer("token");
	client.setProxy("");
	client.setRequestHeader("X-Test", "1");
	client.setRequestBody("body");
	client.perform();
	assert(client.responseHeader("x-a") == "1, 2" || client.responseHeader("x-a") == "2, 1");
	
	client.clearRequest();
	assert(client.url is null);
	assert(client.method == HttpClient.Method.get);
	assert(client.statusCode == 0);
	assert(client.data.length == 0);
	assert(client.responseHeaders.length == 0);
	client.url = "http://localhost/b";
	client.perform();
	auto req = client.getRequests[1];
	assert(req.header("X-Test") is null);
	assert(req.header("Content-Type") is null);
	assert(req.header("Authorization") == "Bearer token");
	assert(req.proxyUrl !is null && req.proxyUrl.length == 0);
	assert(client.performGet!string() == "c");
}

// ヘルパの型変換と失敗
@safe unittest
{
	import std.exception : assertThrown;
	import std.string : representation;
	static struct Data
	{
		int id;
		string name;
	}
	auto client = new HttpClientDummy;
	client.url = "http://localhost/";
	JSONValue jv;
	jv["id"] = 1;
	jv["name"] = "a";
	immutable(ubyte)[] bin = [0, 255];
	client.addDummyResponse(jv);
	client.addDummyResponse(jv);
	client.addDummyResponse(bin);
	client.addDummyResponse("not found", null, 404, "Not Found");
	client.addDummyResponse([cast(ubyte)0xFF].idup);
	
	assert(client.performGet!JSONValue()["id"].integer == 1);
	assert(client.responseHeader("Content-Type") == "application/json");
	const dat = client.performPost!Data(jv);
	assert(dat.id == 1);
	assert(dat.name == "a");
	assert(client.performPost!(immutable(ubyte)[])(bin, "image/png") == bin);
	assertThrown(client.performPost!string("x"));
	assert(client.statusCode == 404);
	assert(client.data == "not found".representation);
	assertThrown(client.performGet!string());
}

// レコードからの一括登録
@safe unittest
{
	import std.exception : assertThrown;
	import std.string : representation;
	auto records = (() @trusted => parseJSON(`[
		{},
		{"code": 201, "reason": "Created", "body": {"id": 1}},
		{"body": "plain", "mimeType": "text/plain"},
		{"bodyBase64": "AAEC", "mimeType": "a/b", "headers": {"Content-Type": "c/d"}}
	]`).array)();
	auto client = new HttpClientDummy;
	client.addDummyResponseRecords(records);
	client.url = "http://localhost/";
	
	client.perform();
	assert(client.statusCode == 200);
	assert(client.statusReason == "OK");
	assert(client.data.length == 0);
	client.perform();
	assert(client.statusCode == 201);
	assert(client.statusReason == "Created");
	assert(client.responseHeader("Content-Type") == "application/json");
	assert(client.data == `{"id":1}`.representation);
	client.perform();
	assert(client.responseHeader("Content-Type") == "text/plain");
	assert(client.data == "plain".representation);
	client.perform();
	assert(client.responseHeader("Content-Type") == "c/d");
	assert(client.data == [0, 1, 2]);
	
	foreach (invalid; [`1`, `{"codes": 200}`, `{"code": 99}`, `{"code": "200"}`,
		`{"body": "a", "bodyBase64": "AA=="}`, `{"headers": {"a": 1}}`])
	{
		auto ary = (() @trusted => [parseJSON(`{}`), parseJSON(invalid)])();
		assertThrown(client.addDummyResponseRecords(ary));
	}
	// 失敗した登録の先頭にある正常なレコードも登録されていないこと
	assertThrown(client.perform());
}

// ログの内容と秘匿
@safe unittest
{
	import std.algorithm : any, canFind, map;
	import std.exception : assertThrown;
	import std.logger : Logger, LogLevel;
	static class MemoryLogger: Logger
	{
		LogLevel[] levels;
		string[] messages;
		this() @safe
		{
			super(LogLevel.all);
		}
		protected override void writeLogMsg(ref LogEntry payload) @safe
		{
			levels ~= payload.logLevel;
			messages ~= payload.msg;
		}
	}
	auto logger = new MemoryLogger;
	auto client = new HttpClientDummy;
	client.setLogger(logger);
	client.url = "http://urluser:urlpass@localhost/path";
	client.setBearer("secret-token");
	client.setProxy("http://proxyuser:proxypass@localhost:8080", "u", "secret-proxy");
	client.setRequestHeader("Cookie", "secret-cookie");
	client.addDummyResponse("response-body", ["Set-Cookie": "secret-session", "Content-Type": "text/plain"]);
	client.setRequestBody("request-body");
	client.perform();
	assert(logger.levels == [LogLevel.trace, LogLevel.info, LogLevel.trace]);
	assert(logger.messages[0].canFind("request-body"));
	assert(logger.messages[1].canFind("http://***@localhost/path status=200 OK length=13"));
	assert(logger.messages[2].canFind("response-body"));
	foreach (secret; ["urlpass", "secret", "proxypass"])
		assert(!logger.messages.any!(a => a.canFind(secret)));
	
	assertThrown(client.perform());
	assert(logger.levels[$ - 1] == LogLevel.warning);
}

@safe unittest
{
	assert(_maskUrl("http://localhost/a@b") == "http://localhost/a@b");
	assert(_maskUrl("user:pass@localhost") == "***@localhost");
	assert(_maskUrl(null) is null);
	assert(_bodyText("application/octet-stream", [1, 2]) == "(2 bytes)");
	assert(_splitUrl("https://u:p@Example.com:8/a/b?c") == UrlParts("https", "example.com", "/a/b"));
	assert(_splitUrl("[::1]:80") == UrlParts("http", "::1", "/"));
}

// ダミーのCookieとリダイレクトの設定
@safe unittest
{
	import std.exception : assertThrown;
	auto client = new HttpClientDummy;
	client.addDummyResponse("", ["Set-Cookie": "a=1\nb=2; Path=/x; Secure\nc=3; Max-Age=100"]);
	client.addDummyResponse("");
	client.addDummyResponse("");
	client.addDummyResponse("", ["set-cookie": "a=; Expires=Thu, 01-Jan-1970 00:00:00 GMT"]);
	client.addDummyResponse("");
	client.addDummyResponse("");
	client.url = "https://example.com/";
	client.setCookie("init", "0");
	client.setCookie("shared", "s", "example.org");
	client.perform();
	assert(client.getCookie("a") == "1");
	assert(client.getCookie("c") == "3");
	assert(client.getCookie("init") is null);
	client.url = "https://example.com/x/y";
	client.setRedirect(false);
	client.perform();
	client.url = "http://sub.example.org/x";
	client.perform();
	client.url = "https://example.com/";
	client.perform();
	assert(client.getCookie("a") is null);
	client.perform();
	client.clearCookies();
	assert(client.getCookie("c") is null);
	client.perform();
	
	auto reqs = client.getRequests;
	assert(reqs[0].header("Cookie") == "init=0");
	assert(reqs[0].redirect && !reqs[0].redirectSpecified);
	assert(reqs[1].header("Cookie") == "a=1; b=2; c=3; init=0");
	assert(!reqs[1].redirect && reqs[1].redirectSpecified);
	assert(reqs[2].header("Cookie") == "shared=s");
	assert(reqs[4].header("Cookie") == "c=3; init=0");
	assert(reqs[5].header("Cookie") is null);
	
	assertThrown(client.setCookie("", "1"));
	assertThrown(client.setCookie("a=b", "1"));
	assertThrown(client.setCookie("a", "1; b=2"));
}

// curlでのGET、認証、ヘッダ、リダイレクト
@safe unittest
{
	import std.string : representation;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	server.addResponse("", ["Location": "/next", "X-Old": "old"], 302, "Found");
	server.addResponse("hello", ["Content-Type": "text/plain", "X-Multi": "a\nb"]);
	auto client = createHttpClientCurl(server.url ~ "/v1");
	client.setProxy("");
	client.setAuthorize("testuser", "password");
	client.setRequestHeader("XXX-Application-Data", "Hogehoge");
	client.perform();
	assert(client.statusCode == 200);
	assert(client.statusReason == "OK");
	assert(client.data == "hello".representation);
	assert(client.responseHeader("Content-Type") == "text/plain");
	assert(client.responseHeader("x-multi") == "a, b");
	assert(client.responseHeader("x-old") is null);
	auto reqs = server.getRequests;
	assert(reqs.length == 2);
	assert(reqs[0].method == "GET");
	assert(reqs[0].path == "/v1");
	assert(reqs[0].header("authorization") == "Basic dGVzdHVzZXI6cGFzc3dvcmQ=");
	assert(reqs[0].header("XXX-Application-Data") == "Hogehoge");
	assert(reqs[1].path == "/next");
}

// curlでのPOST。ハンドルを使い回しても前回の設定が残らず、接続は再利用すること
@safe unittest
{
	import std.string : representation;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	foreach (i; 0 .. 4)
		server.addResponse("{}");
	server.addResponse("none", null, 404, "Not Found");
	auto client = createHttpClientCurl();
	client.setProxy("");
	client.url = server.url;
	client.setBearer("token");
	client.setRequestHeader("X-Once", "1");
	client.setRequestHeader("User-Agent", "test-agent");
	client.performPost!JSONValue("test");
	client.clearRequest();
	client.url = server.url;
	immutable(ubyte)[] bin = [0, 1, 0, 2];
	client.performPost!string(bin);
	client.setRequestHeader("content-type", "a/b");
	client.performPost!string("");
	client.clearRequest();
	client.url = server.url;
	client.method = HttpClient.Method.post;
	client.perform();
	client.method = HttpClient.Method.get;
	client.perform();
	assert(client.statusCode == 404);
	auto reqs = server.getRequests;
	assert(reqs.length == 5);
	assert(reqs[0].method == "POST");
	assert(reqs[0].header("Authorization") == "Bearer token");
	assert(reqs[0].header("Content-Type") == "text/plain; charset=utf-8");
	assert(reqs[0].header("User-Agent") == "test-agent");
	assert(reqs[0].content == "test".representation);
	assert(reqs[1].header("X-Once") is null);
	assert(reqs[1].header("User-Agent") != "test-agent");
	assert(reqs[1].header("Content-Type") == "application/octet-stream");
	assert(reqs[1].content == bin);
	assert(reqs[2].header("Content-Type") == "a/b");
	assert(reqs[2].content.length == 0);
	assert(reqs[3].header("Content-Type") is null);
	assert(reqs[3].header("Content-Length") == "0");
	assert(reqs[4].method == "GET");
	assert(reqs[4].header("Content-Type") is null);
	foreach (req; reqs)
		assert(req.connection == reqs[0].connection);
}

// curlでのCookie、リダイレクト無効、外部から渡したハンドル
// std.net.curl.HTTPのデストラクタが@systemのため、@systemとする
@system unittest
{
	import std.net.curl : HTTP;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	server.addResponse("", ["Set-Cookie": "sid=abc; Path=/\nlang=ja; Expires=Wed, 01-Jan-2098 00:00:00 GMT",
		"Location": "/next"], 302, "Found");
	server.addResponse("");
	server.addResponse("", ["Location": "/next"], 302, "Found");
	server.addResponse("", ["Set-Cookie": "sid=; Max-Age=0; Path=/"]);
	server.addResponse("");
	server.addResponse("");
	auto handle = (() @trusted
	{
		auto ret = HTTP();
		ret.proxy = "";
		return ret;
	})();
	auto client = createHttpClient(handle);
	client.url = server.url;
	client.setCookie("init", "1");
	client.perform();
	assert(client.getCookie("sid") == "abc");
	assert(client.getCookie("lang") == "ja");
	assert(client.getCookie("init") is null);
	
	client.setRedirect(false);
	client.perform();
	assert(client.statusCode == 302);
	assert(client.responseHeader("Location") == "/next");
	
	client.perform();
	assert(client.getCookie("sid") is null);
	
	// 別のホストには、ホストを限定したCookieを送らない
	const url = client.url;
	client.setProxy(server.url);
	client.url = "http://other.invalid/";
	client.perform();
	client.clearCookies();
	client.setProxy("");
	client.url = url;
	client.perform();
	
	auto reqs = server.getRequests;
	assert(reqs.length == 6);
	assert(reqs[0].header("Cookie") == "init=1");
	foreach (value; ["init=1", "sid=abc", "lang=ja"])
	{
		import std.algorithm : canFind;
		assert(reqs[1].header("Cookie").canFind(value));
	}
	assert(reqs[4].header("Cookie") is null);
	assert(reqs[5].header("Cookie") is null);
}

// curlでの認証付きプロキシと通信エラー
@safe unittest
{
	import std.exception : assertThrown;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	server.addResponse("via proxy");
	server.addResponse("no auth");
	server.addResponse("after error");
	auto client = createHttpClientCurl();
	// 名前解決できないホストを指定して、プロキシを経由したことを確認する
	client.url = "http://target.invalid/path";
	client.setProxy(server.url, "proxyuser", "p%41:ss");
	assert(client.performGet!string() == "via proxy");
	client.setProxy(server.url);
	assert(client.performGet!string() == "no auth");
	auto reqs = server.getRequests;
	assert(reqs[0].path == "http://target.invalid/path");
	// "proxyuser:p%41:ss" のBase64
	assert(reqs[0].header("Proxy-Authorization") == "Basic cHJveHl1c2VyOnAlNDE6c3M=");
	assert(reqs[1].header("Proxy-Authorization") is null);
	
	// 閉じたポートへの接続は失敗し、その後も同じインスタンスを使用できる
	auto closed = createHttpMockServer();
	const closedUrl = closed.url;
	closed.close();
	client.clearRequest();
	client.setProxy("");
	client.url = closedUrl;
	assertThrown(client.perform());
	assert(client.statusCode == 0);
	client.url = server.url;
	assert(client.performGet!string() == "after error");
}

// 受信の区切り位置に依存しない行分割
@safe unittest
{
	import std.string : representation;
	const text = "{\"a\":\"あ\"}\r\n\nb\rc\nlast";
	const expected = ["{\"a\":\"あ\"}", "", "b\rc", "last"];
	foreach (pos; 0 .. text.length + 1)
	{
		auto client = new HttpClientDummy;
		client.addDummyStreamResponse([text[0 .. pos], text[pos .. $]]);
		client.url = "http://localhost/";
		string[] lines;
		client.setResponseLineHandler((line)
		{
			lines ~= line.idup;
			return true;
		});
		client.perform();
		assert(lines == expected);
		assert(client.data.length == 0);
		assert(!client.receiveAborted);
	}
}

// Server-Sent Eventsの解析
@safe unittest
{
	const text = "\uFEFF: comment\r\nevent: delta\r\nid: 1\r\ndata: a\r\ndata:b\r\n\r\n"
		~ "event: empty\n\ndata\r\rdata:  c\nretry: 10\n\ndata: incomplete\n";
	const expected = [
		HttpClient.ServerSentEvent("delta", "a\nb", "1"),
		HttpClient.ServerSentEvent("message", "", "1"),
		HttpClient.ServerSentEvent("message", " c", "1")];
	foreach (pos; 0 .. text.length + 1)
	{
		auto client = new HttpClientDummy;
		client.addDummyStreamResponse([text[0 .. pos], text[pos .. $]]);
		client.url = "http://localhost/";
		HttpClient.ServerSentEvent[] events;
		client.setServerSentEventHandler((ev)
		{
			events ~= ev;
			return true;
		});
		client.perform();
		assert(events == expected);
	}
}

// 中断、例外、再入、非2xx、解除
@safe unittest
{
	import std.exception : assertThrown, collectExceptionMsg;
	import std.string : representation;
	auto client = new HttpClientDummy;
	client.url = "http://localhost/";
	
	size_t count;
	client.setResponseChunkHandler((chunk)
	{
		++count;
		assert(client.statusCode == 200);
		assert(client.responseHeader("x-a") == "1");
		return false;
	});
	client.addDummyStreamResponse(["a", "b"], ["X-A": "1"]);
	client.perform();
	assert(count == 1);
	assert(client.receiveAborted);
	assertThrown(client.performGet!string());
	assertThrown(client.performPost!string("x"));
	assert(client.method == HttpClient.Method.get);
	
	// 非2xxはハンドラを呼ばずに本文を蓄積する
	client.addDummyStreamResponse(["err", "or"], null, 500, "NG");
	client.perform();
	assert(count == 1);
	assert(client.data == "error".representation);
	assert(!client.receiveAborted);
	
	client.setResponseLineHandler((line)
	{
		enforce(false, "handler");
		return true;
	});
	client.addDummyStreamResponse(["a\nb\n"]);
	assert(collectExceptionMsg(client.perform()) == "handler");
	assert(client.receiveAborted);
	assert(client.statusCode == 200);
	
	// 改行のない最後の行で送出した例外も再送出する
	client.addDummyResponse("a");
	assert(collectExceptionMsg(client.perform()) == "handler");
	
	client.setResponseLineHandler((line)
	{
		assertThrown(client.perform());
		assertThrown(client.clearRequest());
		return true;
	});
	client.addDummyResponse("a\n");
	client.perform();
	
	client.clearRequest();
	client.url = "http://localhost/";
	client.addDummyStreamResponse(["a", "b"]);
	assert(client.performGet!string() == "ab");
}

// `Request.receive` に対応しない派生クラスでは、まとめて渡す
@safe unittest
{
	import std.string : representation;
	static class BulkClient: HttpClient
	{
		protected override Response performImpl(Request req) @safe
		{
			return Response(200, "OK", null, "a\nb".representation);
		}
	}
	auto client = new BulkClient;
	client.url = "http://localhost/";
	string[] lines;
	client.setResponseLineHandler((line)
	{
		lines ~= line.idup;
		return true;
	});
	client.perform();
	assert(lines == ["a", "b"]);
	assert(client.data.length == 0);
}

// curlでの逐次受信。終端のない応答でも完了前にハンドラが呼ばれる
@safe unittest
{
	import std.exception : assertThrown, collectExceptionMsg;
	import std.string : representation;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	auto client = createHttpClientCurl(server.url);
	client.setProxy("");
	
	server.addStreamResponse(["data: first\n", "\n"], ["Content-Type": "text/event-stream"], false);
	string[] received;
	client.setServerSentEventHandler((ev)
	{
		received ~= ev.data;
		return false;
	});
	client.perform();
	assert(received == ["first"]);
	assert(client.receiveAborted);
	assert(client.statusCode == 200);
	assert(client.responseHeader("content-type") == "text/event-stream");
	
	// 中断後も同じインスタンスで実行できる
	server.addStreamResponse(["{\"n\":1}\n{\"n\"", ":2}\n"]);
	string[] lines;
	client.setResponseLineHandler((line)
	{
		lines ~= line.idup;
		return true;
	});
	client.perform();
	assert(lines == [`{"n":1}`, `{"n":2}`]);
	assert(!client.receiveAborted);
	
	server.addStreamResponse(["x"], null, false);
	client.setResponseChunkHandler((chunk)
	{
		enforce(false, "handler");
		return true;
	});
	assert(collectExceptionMsg(client.perform()) == "handler");
	
	server.addResponse("error body", null, 404, "Not Found");
	client.perform();
	assert(client.statusCode == 404);
	assert(client.data == "error body".representation);
	
	// ハンドラ解除後は本文を蓄積する
	client.setResponseChunkHandler(null);
	server.addStreamResponse(["ab", "cd"]);
	assert(client.performGet!string() == "abcd");
}

// 受信途中の通信エラーは例外とする
@safe unittest
{
	import core.thread : Thread;
	import core.time : msecs;
	import std.exception : assertThrown;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	auto client = createHttpClientCurl(server.url);
	client.setProxy("");
	server.addStreamResponse(["a\n"], null, false);
	string[] lines;
	client.setResponseLineHandler((line)
	{
		lines ~= line.idup;
		// 終端を受信する前にサーバーが切断した状況を作る
		(() @trusted => server.close())();
		return true;
	});
	assertThrown(client.perform());
	assert(lines == ["a"]);
	assert(client.statusCode == 200);
}

// タイムアウトの設定値の記録。 Duration.max は未設定
@safe unittest
{
	import core.time : seconds, msecs;
	import std.exception : assertThrown;
	auto client = new HttpClientDummy;
	client.url = "http://localhost/";
	client.addDummyResponse("a");
	client.perform();
	assert(client.getRequests[0].operationTimeout == Duration.max);
	assert(client.getRequests[0].connectTimeout == Duration.max);
	assert(client.getRequests[0].dataTimeout == Duration.max);
	
	client.setTimeout(3.seconds, 1.seconds, 500.msecs);
	client.addDummyResponse("b");
	client.perform();
	// 1引数の版は、接続と無通信を未設定に戻す
	client.setTimeout(4.seconds);
	client.addDummyResponse("c");
	client.perform();
	// 設定をすべて解除する
	client.setTimeout(Duration.max);
	client.clearRequest();
	client.url = "http://localhost/";
	client.addDummyResponse("d");
	client.perform();
	// 0は上限なしを表す値で、そのまま記録する
	client.setTimeout(Duration.zero, Duration.zero, Duration.zero);
	client.addDummyResponse("e");
	client.perform();
	const reqs = client.getRequests;
	assert(reqs[1].operationTimeout == 3.seconds);
	assert(reqs[1].connectTimeout == 1.seconds);
	assert(reqs[1].dataTimeout == 500.msecs);
	assert(reqs[2].operationTimeout == 4.seconds);
	assert(reqs[2].connectTimeout == Duration.max);
	assert(reqs[2].dataTimeout == Duration.max);
	assert(reqs[3].operationTimeout == Duration.max);
	assert(reqs[4].operationTimeout == Duration.zero);
	assert(reqs[4].connectTimeout == Duration.zero);
	assert(reqs[4].dataTimeout == Duration.zero);
	
	// clearRequestでは解除しない
	client.setTimeout(5.seconds, 6.seconds, 7.seconds);
	client.clearRequest();
	client.url = "http://localhost/";
	client.addDummyResponse("f");
	client.perform();
	assert(client.getRequests[5].operationTimeout == 5.seconds);
	assert(client.getRequests[5].dataTimeout == 7.seconds);
	
	// 負の値は例外で、設定は変わらない
	assertThrown(client.setTimeout(-1.seconds));
	assertThrown(client.setTimeout(1.seconds, -1.msecs, 1.seconds));
	assertThrown(client.setTimeout(1.seconds, 1.seconds, -1.msecs));
	client.addDummyResponse("g");
	client.perform();
	assert(client.getRequests[6].operationTimeout == 5.seconds);
	assert(client.getRequests[6].connectTimeout == 6.seconds);
	assert(client.getRequests[6].dataTimeout == 7.seconds);
}

// Dummyのタイムアウトの再現
@safe unittest
{
	import std.exception : assertNotThrown, assertThrown;
	import std.net.curl : CurlTimeoutException;
	import std.string : representation;
	auto client = new HttpClientDummy;
	client.url = "http://localhost/";
	
	// 接続できずに超過
	client.addDummyResponse("", null, 200, "OK", true);
	assertThrown!CurlTimeoutException(client.perform());
	assert(client.statusCode == 0);
	assert(client.data.length == 0);
	assert(!client.receiveAborted);
	
	// ハンドラがない場合は、受信済みの本文を捨てる
	client.addDummyStreamResponse(["a", "b"], null, 200, "OK", true);
	assertThrown!CurlTimeoutException(client.performGet!string());
	assert(client.data.length == 0);
	
	// 超過した後も、次の応答は通常どおり返る
	client.addDummyResponse("next");
	assert(client.performGet!string() == "next");
	
	// ハンドラがある場合は、受信済みの本文を渡してから超過する
	string[] lines;
	client.setResponseLineHandler((line)
	{
		lines ~= line.idup;
		return true;
	});
	client.addDummyStreamResponse(["a\nb", "c\nd"], ["X-A": "1"], 200, "OK", true);
	assertThrown!CurlTimeoutException(client.perform());
	assert(lines == ["a", "bc"]);
	assert(client.statusCode == 200);
	assert(client.responseHeader("x-a") == "1");
	assert(!client.receiveAborted);
	
	// 2xx以外は、ハンドラに渡さず本文を蓄積する
	lines = null;
	client.addDummyStreamResponse(["err", "or"], null, 500, "NG", true);
	assertThrown!CurlTimeoutException(client.perform());
	assert(lines.length == 0);
	assert(client.statusCode == 500);
	assert(client.data == "error".representation);
	
	// ハンドラが先に中断した場合は、超過しない
	client.setResponseLineHandler((line) => false);
	client.addDummyStreamResponse(["a\n", "b\n"], null, 200, "OK", true);
	assertNotThrown(client.perform());
	assert(client.receiveAborted);
	
	// JSONValueの本文
	client.clearRequest();
	client.url = "http://localhost/";
	client.addDummyResponse(JSONValue(["a": 1]), null, 200, "OK", true);
	assertThrown!CurlTimeoutException(client.perform());
	
	// レコード
	client.addDummyResponseRecords([
		parseJSON(`{"body": "partial", "timeout": true}`),
		parseJSON(`{"body": "ok", "timeout": false}`),
		parseJSON(`{"body": "ok"}`)]);
	assertThrown!CurlTimeoutException(client.perform());
	client.perform();
	client.perform();
	assertThrown(client.addDummyResponseRecords([parseJSON(`{"timeout": "yes"}`)]));
	assertThrown(client.perform());
}

// curlでのタイムアウト。終端を送らない応答で、全体と無通信の超過を確認する
@safe unittest
{
	import core.time : msecs, seconds, MonoTime;
	import std.exception : assertThrown;
	import std.net.curl : CurlTimeoutException;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	auto client = createHttpClientCurl(server.url);
	client.setProxy("");
	
	// 全体
	server.addStreamResponse(["a"], null, false);
	client.setTimeout(500.msecs, 10.seconds, Duration.zero);
	auto start = MonoTime.currTime;
	assertThrown!CurlTimeoutException(client.perform());
	assert(MonoTime.currTime - start < 30.seconds);
	
	// 全体は受信ハンドラがあっても適用され、受信済みの分は渡される
	string[] lines;
	client.setResponseLineHandler((line)
	{
		lines ~= line.idup;
		return true;
	});
	server.addStreamResponse(["a\nb"], null, false);
	assertThrown!CurlTimeoutException(client.perform());
	assert(lines == ["a"]);
	assert(client.statusCode == 200);
	
	// 無通信
	client.setResponseLineHandler(null);
	server.addStreamResponse(["a"], null, false);
	client.setTimeout(Duration.zero, 10.seconds, 1.seconds);
	start = MonoTime.currTime;
	assertThrown!CurlTimeoutException(client.perform());
	assert(MonoTime.currTime - start < 30.seconds);
	
	// 十分に長い値、上限なし、未設定では、通常の応答が成功する
	server.addStreamResponse(["ab", "cd"]);
	client.setTimeout(30.seconds, 10.seconds, 30.seconds);
	assert(client.performGet!string() == "abcd");
	server.addStreamResponse(["ef"]);
	client.setTimeout(Duration.zero, Duration.zero, Duration.zero);
	assert(client.performGet!string() == "ef");
	// 未設定に戻しても、以降の通信ができる(反映済みの値は既定に戻る)
	server.addStreamResponse(["gh"]);
	client.setTimeout(Duration.max);
	assert(client.performGet!string() == "gh");
	server.addStreamResponse(["ij"]);
	client.setTimeout(Duration.max, Duration.max, Duration.max);
	assert(client.performGet!string() == "ij");
}

// Dummyでの中断。状態の保持と解除、ハンドラからの中断
@safe unittest
{
	import std.exception : assertThrown, collectException, collectExceptionMsg;
	auto client = new HttpClientDummy;
	client.url = "http://localhost/";
	client.addDummyResponse("a");
	client.cancel();
	// 解除するまで失敗し続け、応答の消費もリクエストの記録もしない
	assertThrown!HttpCancelledException(client.perform());
	assertThrown!HttpCancelledException(client.performGet!string());
	assert(client.getRequests.length == 0);
	client.clearRequest();
	client.url = "http://localhost/";
	assert(client.performGet!string() == "a");
	
	// 受信中に中断すると、以降の本文を渡さない
	string[] lines;
	client.setResponseLineHandler((line)
	{
		lines ~= line.idup;
		client.cancel();
		return true;
	});
	client.addDummyStreamResponse(["a\n", "b\n"], ["X-A": "1"]);
	assertThrown!HttpCancelledException(client.perform());
	assert(lines == ["a"]);
	assert(client.statusCode == 200);
	assert(client.responseHeader("x-a") == "1");
	
	// 改行のない最後の行を渡したところで中断しても、例外にする
	void reset(bool delegate(scope const(char)[]) @safe handler)
	{
		client.clearRequest();
		client.url = "http://localhost/";
		client.setResponseLineHandler(handler);
	}
	reset((line)
	{
		client.cancel();
		return true;
	});
	client.addDummyResponse("a");
	assertThrown!HttpCancelledException(client.perform());
	
	// ハンドラが送出した例外を優先する
	reset((line)
	{
		client.cancel();
		enforce(false, "handler");
		return true;
	});
	client.addDummyResponse("a\n");
	assert(collectExceptionMsg!Exception(client.perform()) == "handler");
	
	// 通信エラーを伴う場合は、元の例外を保持する
	static class FailClient: HttpClient
	{
		protected override Response performImpl(Request req) @safe
		{
			cancel();
			throw new Exception("network");
		}
	}
	auto failClient = new FailClient;
	failClient.url = "http://localhost/";
	auto e = collectException!HttpCancelledException(failClient.perform());
	assert(e !is null);
	assert(e.next !is null && e.next.msg == "network");
}

// curlでの中断。応答待ち、再利用した接続、受信の途中
@system unittest
{
	import core.thread : Thread;
	import core.time : msecs, seconds, MonoTime;
	import std.exception : assertThrown;
	import std.socket : InternetAddress, TcpSocket;
	// 接続は受け付けるが、応答しないサーバー
	auto listener = new TcpSocket;
	scope (exit)
		listener.close();
	listener.bind(new InternetAddress("127.0.0.1", InternetAddress.PORT_ANY));
	listener.listen(1);
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	auto client = createHttpClientCurl();
	client.setProxy("");
	client.setTimeout(30.seconds);
	
	void checkCancelled()
	{
		auto canceller = new Thread(
		{
			Thread.sleep(200.msecs);
			client.cancel();
		});
		canceller.start();
		scope (exit)
			canceller.join();
		const start = MonoTime.currTime;
		assertThrown!HttpCancelledException(client.perform());
		// 時間切れより十分に短ければ、中断により終わったといえる
		assert(MonoTime.currTime - start < 10.seconds);
	}
	
	// 応答待ち
	client.url = "http://127.0.0.1:" ~ listener.localAddress.toPortString;
	checkCancelled();
	assertThrown!HttpCancelledException(client.perform());
	
	// 解除後の実行と、接続の再利用
	client.clearRequest();
	client.url = server.url;
	server.addResponse("a", ["Set-Cookie": "k=v"]);
	server.addResponse("b");
	assert(client.performGet!string() == "a");
	assert(client.performGet!string() == "b");
	
	// 再利用した接続で、ハンドラなしの受信の途中
	server.addStreamResponse(["c"], null, false);
	checkCancelled();
	auto reqs = server.getRequests;
	assert(reqs.length == 3);
	assert(reqs[0].connection == reqs[1].connection);
	assert(reqs[0].connection == reqs[2].connection);
	
	// ハンドラありの受信の途中
	client.clearRequest();
	client.url = server.url;
	string received;
	client.setResponseChunkHandler((chunk)
	{
		received ~= cast(const(char)[])chunk;
		return true;
	});
	server.addStreamResponse(["d"], null, false);
	checkCancelled();
	assert(received == "d");
	assert(client.statusCode == 200);
	
	// 中断した後も、Cookieを保持して実行できる
	client.clearRequest();
	client.url = server.url;
	server.addResponse("e");
	assert(client.performGet!string() == "e");
	assert(server.getRequests[$ - 1].header("Cookie") == "k=v");
	
	// 接続が残った状態で破棄できる
	destroy(client);
}

// 実行した後のクライアントも、参照がなくなればGCで破棄される
@system unittest
{
	import core.atomic : atomicLoad, atomicOp, atomicStore;
	import core.memory : GC;
	import core.thread : Thread;
	static shared int destroyed;
	static class Client: HttpClientCurl!()
	{
		~this()
		{
			atomicOp!"+="(destroyed, 1);
		}
	}
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	
	void check(bool withHandler)
	{
		enum count = 20;
		foreach (i; 0 .. count)
			server.addResponse("a");
		atomicStore(destroyed, 0);
		// スタックに残る参照の影響を避けるため、別のスレッドで生成して手放す
		auto worker = new Thread(
		{
			foreach (i; 0 .. count)
			{
				auto client = new Client;
				client.setProxy("");
				client.url = server.url;
				if (withHandler)
					client.setResponseChunkHandler((chunk) => true);
				client.perform();
			}
		});
		worker.start();
		worker.join();
		GC.collect();
		// GCは無関係な値を参照とみなすことがあるため、すべての破棄は求めない
		assert(atomicLoad(destroyed) > 0);
	}
	check(false);
	check(true);
}

// 渡したHTTPは、クライアントで実行した後に直接使用できる
@system unittest
{
	import std.net.curl : HTTP;
	auto server = createHttpMockServer();
	scope (exit)
		server.close();
	server.addResponse("a");
	server.addResponse("b");
	auto handle = HTTP();
	auto client = createHttpClient(handle);
	client.setProxy("");
	client.url = server.url;
	assert(client.performGet!string() == "a");
	handle.perform();
	assert(handle.statusLine.code == 200);
	assert(server.getRequests.length == 2);
}

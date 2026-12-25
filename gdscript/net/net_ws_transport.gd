extends RefCounted
## WebSocketPeer transport wrapper (G2-3).
##
## Non-blocking: connect_url() starts the handshake and returns immediately;
## the owner calls poll() once per frame. poll() returns a flat list of events:
##   {"type": "open"}
##   {"type": "message", "text": String}
##   {"type": "close", "code": int, "reason": String}
## A transport never emits "close" more than once and never after close().
##
## The session (net_session.gd) only relies on this duck-typed interface, so a
## FakeTransport with the same four methods can be injected in tests.

var _peer: WebSocketPeer
var _opened_reported := false
var _closed_reported := false
var _last_close_code := 0
var _last_close_reason := ""


func connect_url(url: String) -> int:
	close()
	_peer = WebSocketPeer.new()
	_opened_reported = false
	_closed_reported = false
	_last_close_code = 0
	_last_close_reason = ""
	var err := _peer.connect_to_url(url)
	if err != OK:
		_peer = null
		_closed_reported = true
	return err


func poll() -> Array:
	var events: Array = []
	if _peer == null:
		return events
	_peer.poll()
	var st := _peer.get_ready_state()
	match st:
		WebSocketPeer.STATE_CONNECTING:
			pass
		WebSocketPeer.STATE_OPEN:
			if not _opened_reported:
				_opened_reported = true
				events.append({"type": "open"})
			while _peer.get_available_packet_count() > 0:
				var packet := _peer.get_packet()
				events.append({"type": "message", "text": packet.get_string_from_utf8()})
		WebSocketPeer.STATE_CLOSING:
			pass
		WebSocketPeer.STATE_CLOSED:
			if not _closed_reported:
				_closed_reported = true
				_last_close_code = _peer.get_close_code()
				_last_close_reason = _peer.get_close_reason()
				events.append({
					"type": "close",
					"code": _last_close_code,
					"reason": _last_close_reason,
				})
	return events


func send_text(text: String) -> bool:
	if _peer == null:
		return false
	if _peer.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	return _peer.send_text(text) == OK


func close(code: int = 1000, reason: String = "client disconnect") -> void:
	if _peer == null:
		return
	if _peer.get_ready_state() == WebSocketPeer.STATE_OPEN or _peer.get_ready_state() == WebSocketPeer.STATE_CONNECTING:
		_peer.close(code, reason)
	_peer = null
	_opened_reported = false
	_closed_reported = true


func is_open() -> bool:
	return _peer != null and _peer.get_ready_state() == WebSocketPeer.STATE_OPEN


func get_state() -> int:
	if _peer == null:
		return WebSocketPeer.STATE_CLOSED
	return _peer.get_ready_state()


func get_last_close_code() -> int:
	return _last_close_code


func get_last_close_reason() -> String:
	return _last_close_reason

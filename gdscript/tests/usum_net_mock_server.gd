extends RefCounted
## Minimal in-process WebSocket mock server for usum_net_client_smoke.gd.
##
## Transports: TCPServer on 127.0.0.1:<ephemeral>, server-side WebSocketPeer
## via WebSocketPeer.accept_stream(tcp). Text JSON frames only (same shape as
## the real Java server). The mock never validates the protocol — tests inspect
## what the client sent and script replies explicitly.
##
## Usage:
##   var mock := MockServer.new(); assert(mock.start())
##   client.connect_to_server("ws://127.0.0.1:%d" % mock.get_port())
##   each frame: mock.poll();  (client polls itself in _process or via client.poll)
##
## Deliberately no class_name: the smoke test loads this with preload().

const CLIENT_ID_PREFIX := "s-"

var accept_enabled: bool = true
var accepted_count: int = 0
var send_counter: int = 0
## All parsed client messages in arrival order:
##   {client: int, raw: String, type: String, id: String, v: int, payload: Dictionary}
var received: Array = []
## Raw client frames that were not a JSON object:
##   {client: int, raw: String}
var bad_frames: Array = []

# client id -> {peer: WebSocketPeer, tcp: StreamPeerTCP, open: bool, announced: bool}
var _clients: Dictionary = {}
var _pending_tcp: Array = []
var _tcp: TCPServer = null
var _next_client_id: int = 1
var _latest_client_id: int = -1


func start() -> bool:
	_tcp = TCPServer.new()
	var err: int = _tcp.listen(0, "127.0.0.1")
	return err == OK


func get_port() -> int:
	if _tcp == null:
		return 0
	return _tcp.get_local_port()


func is_listening() -> bool:
	return _tcp != null and _tcp.is_listening()


## Stop accepting new connections and close all existing ones. The port is
## released, so a later client retry is refused (connection refused) — use
## accept_enabled=false to simply delay accepting while keeping the port bound.
func stop_listening() -> void:
	accept_enabled = false
	_pending_tcp.clear()
	for cid in _clients.keys():
		var c: Dictionary = _clients[cid]
		_dispose_peer(c)
	_clients.clear()
	if _tcp != null:
		_tcp.stop()
		_tcp = null


func set_accepting(enabled: bool) -> void:
	accept_enabled = enabled


func poll() -> void:
	if _tcp != null and _tcp.is_listening() and accept_enabled:
		while _tcp.is_connection_available():
			var tcp: StreamPeerTCP = _tcp.take_connection()
			if tcp != null:
				_pending_tcp.append(tcp)

	# Wrap newly accepted TCP streams in server-side WebSocketPeers.
	var pending_now: Array = _pending_tcp
	_pending_tcp = []
	for tcp in pending_now:
		var ws := WebSocketPeer.new()
		ws.accept_stream(tcp)
		var cid: int = _next_client_id
		_next_client_id += 1
		accepted_count += 1
		_latest_client_id = cid
		_clients[cid] = {"peer": ws, "tcp": tcp, "open": false, "announced": false}

	var to_drop: Array = []
	for cid in _clients.keys():
		var c: Dictionary = _clients[cid]
		var ws: WebSocketPeer = c["peer"]
		ws.poll()
		var st: int = ws.get_ready_state()
		if st == WebSocketPeer.STATE_OPEN:
			c["open"] = true
			c["announced"] = true
			_read_from(cid, c)
		elif st == WebSocketPeer.STATE_CLOSED:
			to_drop.append(cid)
	for cid in to_drop:
		var c: Dictionary = _clients[cid]
		_clients.erase(cid)
		if c["tcp"] != null:
			c["tcp"].disconnect_from_host()


func _read_from(cid: int, c: Dictionary) -> void:
	var ws: WebSocketPeer = c["peer"]
	var guard := 0
	while ws.get_available_packet_count() > 0 and guard < 256:
		guard += 1
		var pkt: PackedByteArray = ws.get_packet()
		# was_string_packet() refers to the packet just fetched by get_packet().
		var was_string: bool = ws.was_string_packet()
		if not was_string:
			continue
		var raw: String = pkt.get_string_from_utf8()
		var parsed = JSON.parse_string(raw)
		if not (parsed is Dictionary):
			bad_frames.append({"client": cid, "raw": raw})
			continue
		var msg: Dictionary = parsed
		received.append({
			"client": cid,
			"raw": raw,
			"type": str(msg.get("type", "")),
			"id": str(msg.get("id", "")),
			"v": int(msg.get("v", 0)),
			"payload": msg.get("payload", {}),
			"msg": msg,
		})


func _dispose_peer(c: Dictionary) -> void:
	var ws: WebSocketPeer = c["peer"]
	if ws != null:
		if ws.get_ready_state() == WebSocketPeer.STATE_OPEN:
			ws.close(1000, "mock_shutdown")
			ws.poll()
	if c["tcp"] != null:
		c["tcp"].disconnect_from_host()


func get_open_client_ids() -> Array:
	var out: Array = []
	for cid in _clients.keys():
		if bool(_clients[cid]["open"]):
			out.append(cid)
	return out


func get_latest_client_id() -> int:
	return _latest_client_id


func get_open_client_count() -> int:
	return get_open_client_ids().size()


## Send one protocol message to a client. When `id` is empty an `s-%06d` id
## is generated. Returns true on success.
func send_to(client_id: int, msg_type: String, payload: Dictionary, id: String = "") -> bool:
	var msg_id: String = id
	if msg_id == "":
		send_counter += 1
		msg_id = "%s%06d" % [CLIENT_ID_PREFIX, send_counter]
	var envelope := {
		"v": 1,
		"id": msg_id,
		"type": msg_type,
		"payload": payload,
	}
	return send_raw(client_id, JSON.stringify(envelope))


func send_raw(client_id: int, text: String) -> bool:
	if not _clients.has(client_id):
		return false
	var ws: WebSocketPeer = _clients[client_id]["peer"]
	if ws.get_ready_state() != WebSocketPeer.STATE_OPEN:
		return false
	var err: int = ws.send_text(text)
	return err == OK


## Abruptly drop the client's TCP connection (no WebSocket close frame), as a
## server crash / network cut would look from the client's point of view.
func drop_client(client_id: int) -> bool:
	if not _clients.has(client_id):
		return false
	var c: Dictionary = _clients[client_id]
	_clients.erase(client_id)
	c["open"] = false
	var ws: WebSocketPeer = c["peer"]
	if ws != null:
		# Closing the underlying stream directly avoids a clean close handshake.
		var tcp: StreamPeerTCP = c["tcp"]
		if tcp != null:
			tcp.disconnect_from_host()
	return true


## Drop every currently connected client (keeps the listener bound/accepting).
func drop_all() -> void:
	for cid in _clients.keys():
		drop_client(cid)


func count_received(msg_type: String) -> int:
	var n := 0
	for m in received:
		if m["type"] == msg_type:
			n += 1
	return n


func get_received_of_type(msg_type: String) -> Array:
	var out: Array = []
	for m in received:
		if m["type"] == msg_type:
			out.append(m)
	return out


func get_last_received() -> Dictionary:
	if received.is_empty():
		return {}
	return received[received.size() - 1]

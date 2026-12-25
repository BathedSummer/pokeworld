extends RefCounted
## In-memory stand-in for net_ws_transport.gd (same duck-typed interface).
## The test pushes raw events into `events`; every send is recorded in `sent`.

var url := ""
var connect_err := OK
var send_ok := true
var closed := false
var events: Array = []
var sent: Array[String] = []
var disconnect_calls := 0


func connect_url(u: String) -> int:
	url = u
	return connect_err


func poll() -> Array:
	var out := events.duplicate()
	events.clear()
	return out


func send_text(text: String) -> bool:
	if closed or not send_ok:
		return false
	sent.append(text)
	return true


func close(_code: int = 1000, _reason: String = "") -> void:
	disconnect_calls += 1
	closed = true

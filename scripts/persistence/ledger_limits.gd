extends RefCounted
## Shared limits. Byte budget reserves 4 MiB for bounded non-ledger state.
const MAX_ENTRIES: int = 50000
const MAX_CASH: int = 1000000000000
const MAX_ENCODED_BYTES: int = 12 * 1024 * 1024

static func encoded_bytes(entry: Dictionary) -> int:
	# Ledger JSON is nested inside payload_json; include outer escaping and comma.
	return JSON.stringify(JSON.stringify(entry, "", true, true)).to_utf8_buffer().size() + 1

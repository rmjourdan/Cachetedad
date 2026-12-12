-- Wire: payload codec (C_EncodingUtil CBOR -> Deflate -> Base64) and splitting into addon-message
-- parts with a readable header "<proto>:<id>:<index>:<total>:<data>". Pure except NativeCodec.
local _, ns = ...
local Wire = {}
ns.Wire = Wire

local MAX_LEN = 255          -- addon message text limit
local MAX_PARTS = 64         -- ~15 KB per logical message
local TTL = 60               -- seconds an incomplete message waits for its parts
local MAX_OPEN = 4           -- incomplete messages kept per sender
Wire.MAX_LEN, Wire.MAX_PARTS = MAX_LEN, MAX_PARTS

function Wire.NativeCodec()
	local E = C_EncodingUtil
	if not (E and E.SerializeCBOR and E.DeserializeCBOR and E.CompressString and E.DecompressString
		and E.EncodeBase64 and E.DecodeBase64) then return nil end
	local method = Enum and Enum.CompressionMethod and Enum.CompressionMethod.Deflate
	return {
		encode = function(value)
			local s = ns.Call(E.SerializeCBOR, value)
			if type(s) ~= "string" then return nil end
			s = ns.Call(E.CompressString, s, method)
			if type(s) ~= "string" then return nil end
			return ns.Call(E.EncodeBase64, s)
		end,
		decode = function(text)
			local s = ns.Call(E.DecodeBase64, text)
			if type(s) ~= "string" then return nil end
			s = ns.Call(E.DecompressString, s, method)
			if type(s) ~= "string" then return nil end
			local v = ns.Call(E.DeserializeCBOR, s)
			return type(v) == "table" and v or nil
		end,
	}
end

local B36 = "0123456789abcdefghijklmnopqrstuvwxyz"
local counter = math.random and math.random(0, 46655) or 0
function Wire.NewId()
	counter = (counter + 1) % 46656
	local n, s = counter, ""
	for _ = 1, 3 do
		local d = n % 36
		s = B36:sub(d + 1, d + 1) .. s
		n = (n - d) / 36
	end
	return s
end

-- Splits a payload into parts; nil when it needs more than MAX_PARTS.
function Wire.Split(payload, id)
	local per = MAX_LEN - #(ns.PROTO .. ":" .. id .. ":99:99:")
	local n = math.max(1, math.ceil(#payload / per))
	if n > MAX_PARTS then return nil end
	local parts = {}
	for i = 1, n do
		parts[i] = ns.PROTO .. ":" .. id .. ":" .. i .. ":" .. n .. ":" .. payload:sub((i - 1) * per + 1, i * per)
	end
	return parts
end

-- Reassembles parts per sender. Feed returns the payload when a message is complete, else nil and
-- a reason for rejected parts ("malformed", "proto" (+ the peer's proto), "flood").
function Wire.NewAssembler()
	local open = {}   -- sender -> { [id] = { n, got, parts, at } }
	local A = {}
	function A.Feed(sender, text, now)
		local proto, id, i, n, data = text:match("^(%d+):(%w+):(%d+):(%d+):(.*)$")
		if not proto then return nil, "malformed" end
		proto, i, n = tonumber(proto), tonumber(i), tonumber(n)
		if proto ~= ns.PROTO then return nil, "proto", proto end
		if n < 1 or n > MAX_PARTS or i < 1 or i > n then return nil, "malformed" end
		if n == 1 then return data end
		local s = open[sender]
		if not s then s = {}; open[sender] = s end
		local count = 0
		for mid, b in pairs(s) do
			if now - b.at > TTL then s[mid] = nil; ns.Count("incomplete") else count = count + 1 end
		end
		local b = s[id]
		if not b then
			if count >= MAX_OPEN then return nil, "flood" end
			b = { n = n, got = 0, parts = {}, at = now }
			s[id] = b
		elseif b.n ~= n then
			s[id] = nil
			return nil, "malformed"
		end
		if not b.parts[i] then b.parts[i] = data; b.got = b.got + 1 end
		b.at = now
		if b.got < n then return nil end
		s[id] = nil
		return table.concat(b.parts, "", 1, n)
	end
	return A
end

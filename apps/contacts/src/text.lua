-- Text encodings of imported files: UTF-8 (with or without a BOM), UTF-16 (Windows exports with a
-- BOM), and the Windows code pages old Outlook and Excel exports use: Western (1252) and Turkish
-- (1254). Everything is UTF-8 inside the app.
local T = {}

T.NAMES = { utf8 = 'UTF-8', cp1252 = 'Western (1252)', cp1254 = 'Turkish (1254)' }
T.ORDER = { 'utf8', 'cp1252', 'cp1254' }

local C1252 = {
  [0x80] = 0x20AC, [0x82] = 0x201A, [0x83] = 0x0192, [0x84] = 0x201E, [0x85] = 0x2026, [0x86] = 0x2020,
  [0x87] = 0x2021, [0x88] = 0x02C6, [0x89] = 0x2030, [0x8A] = 0x0160, [0x8B] = 0x2039, [0x8C] = 0x0152,
  [0x8E] = 0x017D, [0x91] = 0x2018, [0x92] = 0x2019, [0x93] = 0x201C, [0x94] = 0x201D, [0x95] = 0x2022,
  [0x96] = 0x2013, [0x97] = 0x2014, [0x98] = 0x02DC, [0x99] = 0x2122, [0x9A] = 0x0161, [0x9B] = 0x203A,
  [0x9C] = 0x0153, [0x9E] = 0x017E, [0x9F] = 0x0178,
}
local C1254 = {}
for k, v in pairs(C1252) do C1254[k] = v end
C1254[0x8E], C1254[0x9E] = nil, nil
C1254[0xD0], C1254[0xDD], C1254[0xDE] = 0x011E, 0x0130, 0x015E   -- Ğ İ Ş
C1254[0xF0], C1254[0xFD], C1254[0xFE] = 0x011F, 0x0131, 0x015F   -- ğ ı ş
local TABLES = { cp1252 = C1252, cp1254 = C1254 }

-- the bytes of a code page as UTF-8; an unused byte becomes '?'
function T.convert(s, enc)
  local t = TABLES[enc]
  if not t then return s end
  return (s:gsub('[\128-\255]', function(c)
    local b = c:byte()
    local cp = t[b] or (b >= 0xA0 and b) or nil
    return cp and utf8.char(cp) or '?'
  end))
end

-- the end of s may cut a character in two: true when the rest is valid UTF-8 (only an unfinished
-- sequence at the very end is forgiven: a lead byte and fewer continuation bytes than it needs)
function T.valid_utf8(s)
  if utf8.len(s) then return true end
  for k = 1, 3 do
    local b = s:byte(#s - k + 1)
    if not b then return false end
    if b >= 0xC0 then
      local need = b >= 0xF0 and 4 or b >= 0xE0 and 3 or 2
      if k >= need then return false end
      for j = #s - k + 2, #s do local c = s:byte(j); if c < 0x80 or c >= 0xC0 then return false end end
      return utf8.len(s:sub(1, #s - k)) ~= nil
    elseif b < 0x80 then return false end
  end
  return false
end

-- the encoding of a file from its first bytes: 'utf8', 'utf8bom', 'utf16le', 'utf16be', 'cp1252' or
-- 'cp1254' (Ğ İ Ş ğ ı ş are bytes Western text hardly uses)
-- cut: head is only the start of the file (its last character may be cut in two)
function T.detect(head, cut)
  if head:sub(1, 3) == '\239\187\191' then return 'utf8bom' end
  if head:sub(1, 2) == '\255\254' then return 'utf16le' end
  if head:sub(1, 2) == '\254\255' then return 'utf16be' end
  if utf8.len(head) or (cut and T.valid_utf8(head)) then return 'utf8' end
  if head:find('[\208\221\222\240\253\254]') then return 'cp1254' end
  return 'cp1252'
end

-- UTF-16 to UTF-8; returns the text and the bytes left for the next chunk (an odd byte, or the
-- first half of a surrogate pair)
function T.utf16(s, be)
  local out, i, n = {}, 1, #s
  local function unit(k)
    local a, b = s:byte(k, k + 1)
    if be then return a * 256 + b end
    return b * 256 + a
  end
  while i + 1 <= n do
    local u = unit(i)
    if u >= 0xD800 and u <= 0xDBFF then
      if i + 3 > n then break end
      local u2 = unit(i + 2)
      if u2 >= 0xDC00 and u2 <= 0xDFFF then
        u = 0x10000 + (u - 0xD800) * 1024 + (u2 - 0xDC00)
        i = i + 2
      else
        u = 0xFFFD
      end
    elseif u >= 0xDC00 and u <= 0xDFFF then
      u = 0xFFFD
    end
    out[#out + 1] = utf8.char(u)
    i = i + 2
  end
  return table.concat(out), s:sub(i)
end

-- a file read chunk by chunk, as UTF-8 text (code pages are left as bytes: a CSV's encoding can
-- still be changed on the check page; T.convert turns them into text later)
function T.decoder(head, cut)
  local enc = T.detect(head, cut)
  local D = { enc = enc, first = true, rest = '' }
  function D:feed(chunk)
    if self.first then
      self.first = false
      if enc == 'utf8bom' then chunk = chunk:sub(4)
      elseif enc == 'utf16le' or enc == 'utf16be' then chunk = chunk:sub(3) end
    end
    if enc == 'utf16le' or enc == 'utf16be' then
      local out
      out, self.rest = T.utf16(self.rest .. chunk, enc == 'utf16be')
      return out
    end
    return chunk
  end
  -- the encoding cells are still in: only code pages are converted later
  function D:cells() return (enc == 'cp1252' or enc == 'cp1254') and enc or 'utf8' end
  return D
end

-- a cell or value as valid UTF-8 for drawing (a text cut in a wrong encoding draws nothing)
function T.clean(s, enc)
  if enc and TABLES[enc] then return T.convert(s, enc) end
  if utf8.len(s) then return s end
  return T.convert(s, 'cp1252')
end

-- ASCII spaces only (%s may also match 0xA0, the second byte of some letters)
function T.trim(s) return (tostring(s or ''):gsub('^[ \t\r\n]+', ''):gsub('[ \t\r\n]+$', '')) end

return T

-- Doc. Downloader: files from shared cloud links (Yandex Disk now) onto the reader. Links live in
-- links.txt in the app folder ("yandex = Title | link"), or are added in the app. A link is listed
-- once and kept on the card: search and folders then work offline. A tapped file shows its page
-- with a large cover; Download saves it to Downloads, Documents or Public.
local links = require('links')
local yandex = require('yandex')
local gdrive = require('gdrive')
local webdav = require('webdav')
local store = require('store')
local browse = require('browse')
local download = require('download')
local covers = require('covers')

local W, H = 480, 800
local HEAD = 52
local BTN = 48
local LROW = 72          -- a row on the links screen
local ROW = 96           -- a row on a link's screen (cover 60 x 84)
local MSG_MS = 4000
local LINKS = 'links.txt'
local MAX_RESULTS = 300
local SERVICES = { { id = 'yandex', name = 'Yandex' }, { id = 'gdrive', name = 'Google Drive' },
  { id = 'webdav', name = 'WebDAV' } }   -- the services that work now
local SVC = { yandex = yandex, gdrive = gdrive, webdav = webdav }   -- each: crawl(ctx, link, key, progress, done), check(ctx, url, cb)

local screen = 'links'   -- links | add | listing | link | file | settings
local ERR = nil
local msg, msg_until = nil, 0
local parsed = { entries = {}, errors = {}, lines = {} }
local service = 'yandex'
local lpage = 1
local cur = nil          -- the open link: { entry, key }
local dir = '/'
local query = ''
local view = nil         -- { dirs, files } of the folder, or { results, more } of a search
local page = 1
local file = nil         -- the file whose page is open
local file_from = 'link' -- the screen a file's page goes back to
local gquery = ''        -- the search over all links (start screen), its results and page
local gview = nil
local gpage = 1
local crawl = nil        -- the running listing, with its file count so far
local crawl_n = 0
local add = { service = 'yandex', title = '', url = '', user = '', password = '', checking = false }
local down = nil
local held = false
local shown_key = nil    -- the rows covers were asked for

------------------------------------------------------------------ helpers

local function now() return kit.now_ms() or 0 end
local function F(n) return kit.font(n) end
local function inside(x, y, rx, ry, rw, rh) return x >= rx and x < rx + rw and y >= ry and y < ry + rh end
local function size_text(n)
  n = tonumber(n) or 0
  if n < 1024 then return n .. ' B' end
  if n < 1048576 then return ((n + 512) // 1024) .. ' KB' end
  return string.format('%.1f MB', n / 1048576)
end
local function plural(n, one, many) return n .. ' ' .. (n == 1 and one or (many or one .. 's')) end
local function say(s)
  msg, msg_until = s, now() + MSG_MS
  pcall(function() ctx:after(MSG_MS + 50, function() kit.refresh() end) end)
end

local WORDS = {
  no_network = 'No Wi-Fi connection.', timeout = 'The server did not answer in time.',
  io_error = 'Network or card error.', link_gone = 'The link is gone or not public.',
  rate_limited = 'Yandex asks to wait a minute (too many requests).', too_big = 'The answer was too big.',
  no_range = 'Too big for the reader: over 8 MB and the server cannot send it in parts.',
  bad_redirect = 'The download address did not work.', too_many_redirects = 'The download address did not work.',
  card_full = 'The card is full.', cancelled = 'Stopped.', bad_answer = 'Unexpected answer from the server.',
  out_of_memory = 'Not enough memory.', limit_exceeded = 'Too many files in the app folder.',
  app_folder_full = 'The app folder is full (512 files): remove files from it by USB.',
  path_too_long = 'The folder path is too long for the reader to ask for.',
  changed = 'The file changed on the server: Refresh the link, then try again.',
  drive_scan_page = 'Google Drive sent its "cannot scan for viruses" page: files over about 100 MB cannot be fetched directly.',
  not_a_drive_link = 'Not a Google Drive folder or file link.',
  wrong_login = 'Wrong user or password.',
  not_webdav = 'This server does not answer as WebDAV.',
}
local function words(err)
  if not err then return '' end
  local st = tostring(err):match('^http_(%d+)$')
  if st then return 'Server error ' .. st .. '.' end
  return WORDS[err] or tostring(err)
end

local function service_name(id)
  for _, s in ipairs(SERVICES) do if s.id == id then return s.name end end
  return id:sub(1, 1):upper() .. id:sub(2)
end
local function supported(id)
  for _, s in ipairs(SERVICES) do if s.id == id then return true end end
  return false
end

local function st() return ctx.state or {} end
local function save_state() pcall(function() ctx:save_state() end) end
local function settings()
  local s = st()
  return { folder = s.folder or 'Downloads', subfolder = s.subfolder ~= false, covers = s.covers or 'folders',
    types = s.types or '' }
end

local function load_links()
  local text = ctx.files:read(LINKS) or ''
  parsed = links.parse(text)
end

local function write_links(text)
  local ok, err = ctx.files:write(LINKS, text)
  if not ok then say(words(err)); return false end
  load_links()
  return true
end

-- the links of one service, or all of them (svc nil), in file order
local function entries_of(svc)
  local out = {}
  for i, en in ipairs(parsed.entries) do
    if svc == nil or en.service == svc then out[#out + 1] = { e = en, index = i } end
  end
  return out
end

------------------------------------------------------------------ drawing pieces

local function draw_head(gg, title, back, right)
  local x = 12
  if back then kit.button(gg, 8, 4, 48, 44, '<'); x = 66 end
  local rw = right and (kit.width(F('small'), right) + 24) or 0
  local room = W - x - 12 - (right and rw + 8 or 0)
  local t = title
  while #t > 1 and kit.width(F('medium'), t) > room do t = kit.drop_last(t) end
  if t ~= title then t = t .. '…' end
  gg:text(x, 14, t, { font = F('medium') })
  if right then kit.button(gg, W - 8 - rw, 4, rw, 44, right, { font = 'small' }) end
  gg:line(0, HEAD, W, HEAD)
end

local function draw_msg(gg)
  if msg and now() < msg_until then
    local lines = kit.wrap(msg, 'small', W - 40)
    local h = #lines * 24 + 16
    local y = H - BTN - 20 - h
    gg:rect(12, y, W - 24, h, { fill = true, color = 0 })
    gg:rect(12, y, W - 24, h)
    for i, l in ipairs(lines) do gg:text(20, y + 8 + (i - 1) * 24, l, { font = F('small') }) end
  end
end

local function pages(n, per) return math.max(1, (n + per - 1) // per) end

local function draw_pager(gg, p, n)
  if n <= 1 then return end
  local y = H - BTN - 8
  kit.button(gg, 12, y, 80, BTN, '<')
  kit.button(gg, W - 92, y, 80, BTN, '>')
  local s = p .. ' / ' .. n
  gg:text((W - kit.width(F('small'), s)) // 2, y + 14, s, { font = F('small') })
end

------------------------------------------------------------------ links screen

local function links_layout()
  local box_y = HEAD + 8
  local y0 = box_y + BTN + 10
  local per = (H - y0 - BTN - 24 - 36) // LROW
  return y0, per, box_y
end

-- all links in one list, the service written beside each title; Add link lives in Settings
local function draw_links(gg)
  draw_head(gg, 'Doc. Downloader', false, 'Settings')
  local y0, per, box_y = links_layout()
  local list = entries_of(nil)
  gg:rect(12, box_y, W - 24, BTN)
  gg:text(24, box_y + 12, 'Search all links…', { font = F('small') })
  if #list == 0 then
    local y = y0 + 6
    local paras = {
      'No links yet.',
      'Add one in Settings > Add link, or write lines like this in ' .. ctx.files.path .. '/' .. LINKS .. ' by USB:',
      'yandex = My files | https://disk.yandex.com/d/...',
      'gdrive = Books | https://drive.google.com/drive/folders/...',
      'webdav = Koofr | https://app.koofr.net/dav/Koofr/ | user;app-password',
    }
    for _, p in ipairs(paras) do
      for _, l in ipairs(kit.wrap(p, 'small', W - 24)) do gg:text(12, y, l, { font = F('small') }); y = y + 24 end
      y = y + 10
    end
  end
  local n = pages(#list, per)
  if lpage > n then lpage = n end
  local last = st().last
  for i = 1, per do
    local it = list[(lpage - 1) * per + i]
    if not it then break end
    local y = y0 + (i - 1) * LROW
    local e = it.e
    local label = service_name(e.service)
    local lw = kit.width(F('small'), label)
    gg:text(W - 12 - lw, y + 14, label, { font = F('small') })
    local mark = (last == e.url) and '• ' or ''
    local t = mark .. e.title
    while #t > 1 and kit.width(F('medium'), t) > W - 36 - lw do t = kit.drop_last(t) end
    if t ~= mark .. e.title then t = t .. '…' end
    gg:text(12, y + 8, t, { font = F('medium') })
    local sub
    if not supported(e.service) then sub = 'Not supported yet'
    else
      local c = store.count(ctx, store.key(e.url))
      sub = c and plural(c, 'file') or 'Not listed yet: tap to list'
    end
    gg:text(12, y + 40, kit.short(sub, 46), { font = F('small') })
    gg:line(12, y + LROW - 2, W - 12, y + LROW - 2)
  end
  if #parsed.errors > 0 then
    local l = parsed.errors[1].line
    local s2 = (#parsed.errors == 1 and ('Line ' .. l) or (#parsed.errors .. ' lines')) .. ' of ' .. LINKS .. ' not read'
    gg:text(12, H - BTN - 8 - 30, kit.short(s2, 46), { font = F('small') })
  end
  draw_pager(gg, lpage, n)
end

local function links_row_at(x, y)
  local y0, per = links_layout()
  local list = entries_of(nil)
  if y >= y0 and y < y0 + per * LROW then return list[(lpage - 1) * per + (y - y0) // LROW + 1] end
end

------------------------------------------------------------------ a link: folders and search

local function link_layout()
  local box_y = HEAD + 8
  local y0 = box_y + BTN + 10
  if query == '' and dir ~= '/' then y0 = y0 + 26 end
  local per = (H - y0 - BTN - 16) // ROW
  return box_y, y0, per
end

-- the rows of the view: subfolders first, then files; a big folder's files are read when shown
local function nrows()
  if not view then return 0 end
  if view.results then return #view.results end
  return #view.dirs + view.nfiles
end

local function row(i)
  if view.results then return view.results[i] end
  if i <= #view.dirs then
    local d = view.dirs[i]
    d.is_dir = true
    return d
  end
  return view.file(i - #view.dirs)
end

local function visible()
  local _, _, per = link_layout()
  local out = {}
  for i = 1, per do
    local k = (page - 1) * per + i
    if k > nrows() then break end
    local r = row(k)
    if r then out[#out + 1] = r end
  end
  return out
end

-- asks for the covers of the visible files when they changed
local function want_covers()
  if screen ~= 'link' or not cur then return end
  local files, ids = {}, {}
  for _, r in ipairs(visible()) do
    if not r.is_dir then files[#files + 1] = r; ids[#ids + 1] = r.path end
  end
  local k = cur.key .. '|' .. query .. '|' .. dir .. '|' .. page .. '|' .. table.concat(ids, '|')
  if k == shown_key then return end
  shown_key = k
  covers.set_mode(settings().covers)
  covers.show(ctx, cur.entry.url, cur.key, query == '' and dir or nil, files, query == '' and 'folder' or 'search', cur.entry.service)
end

local function load_view()
  pcall(function() ctx.budget:extend() end)
  local types = links.types(settings().types)
  view = nil
  local t0 = now()
  if query ~= '' then
    local res, more = browse.search(ctx, cur.key, query, MAX_RESULTS, types, dir)
    view = { results = res, more = more }
  else
    view = browse.folder(ctx, cur.key, dir, types)
  end
  -- how long a view took on the reader, in debug.txt (a tap is killed past its time limit)
  pcall(function()
    local n = ctx.files:size('debug.txt')
    if n and n > 30000 then return end
    ctx.files:append('debug.txt', 'view ' .. (query ~= '' and 'search' or 'folder') .. ' ' .. (now() - t0) .. ' ms, '
      .. nrows() .. ' rows, ' .. (store.count(ctx, cur.key) or 0) .. ' in list\n')
  end)
  page = 1
  shown_key = nil
end

local function ext_of(name) return (name:match('%.([%w]+)$') or ''):upper():sub(1, 4) end

local function row_status(r)
  local s = download.state(r.path)
  if not s then return nil end
  if s.status == 'queued' then return 'Waiting' end
  if s.status == 'running' then
    if (r.size or 0) == 0 and (s.size or 0) == 0 then return 'Downloading ' .. size_text(s.bytes or 0) end
    return 'Downloading ' .. (s.pct or 0) .. '%'
  end
  if s.status == 'done' then return 'Saved' end
  return words(s.err)
end

local function draw_cover_box(gg, x, y, w, h, r, img)
  if img then
    gg:image(img, x + (w - (img.width or w)) // 2, y + (h - (img.height or h)) // 2)
  else
    gg:rect(x, y, w, h)
    local e = ext_of(r.name)
    gg:text(x + (w - kit.width(F('small'), e)) // 2, y + h // 2 - 12, e, { font = F('small') })
  end
end

local function draw_link(gg)
  local title = cur.entry.title
  if query == '' and dir ~= '/' then title = dir:match('([^/]+)$') or title end
  draw_head(gg, title, true, 'Refresh')
  local box_y, y0, per = link_layout()
  gg:rect(12, box_y, W - 24, BTN)
  if query == '' then
    local hint = dir == '/' and ('Search all ' .. plural(store.count(ctx, cur.key) or 0, 'file') .. '…')
      or ('Search in ' .. kit.short(dir:match('([^/]+)$') or dir, 28) .. '…')
    gg:text(24, box_y + 12, hint, { font = F('small') })
  else
    gg:text(24, box_y + 12, kit.short(query, 34), { font = F('medium') })
    gg:text(W - 48, box_y + 12, 'X', { font = F('medium') })
  end
  if query == '' and dir ~= '/' then
    gg:text(12, box_y + BTN + 6, kit.short(cur.entry.title .. dir, 46), { font = F('small') })
  end
  local all = nrows()
  if view and view.results and all == 0 then gg:text(12, y0 + 10, 'Nothing found.', { font = F('small') }) end
  if view and not view.results and all == 0 then
    gg:text(12, y0 + 10, settings().types ~= '' and 'No ' .. settings().types .. ' files here.' or 'This folder is empty.', { font = F('small') })
  end
  for i, r in ipairs(visible()) do
    local y = y0 + (i - 1) * ROW
    if r.is_dir then
      gg:rect(12, y + 18, 60, 52)
      gg:text(30, y + 30, '>', { font = F('medium') })
      gg:text(84, y + 18, kit.short(r.name, 30), { font = F('medium') })
      gg:text(84, y + 52, plural(r.count, 'file'), { font = F('small') })
    else
      draw_cover_box(gg, 12, y + 6, 60, 84, r, covers.image(r.path))
      local lines = kit.wrap(r.name, 'small', W - 84 - 70)
      gg:text(84, y + 6, lines[1] or '', { font = F('small') })
      if lines[2] then gg:text(84, y + 30, kit.short(lines[2], 30), { font = F('small') }) end
      local parts = {}
      if (r.size or 0) > 0 then parts[#parts + 1] = size_text(r.size) end
      if view.results then parts[#parts + 1] = (r.dir == '/' and cur.entry.title or r.dir:match('([^/]+)$') or r.dir) end
      local sub = table.concat(parts, ' · ')
      gg:text(84, y + 56, kit.short(row_status(r) or sub, 32), { font = F('small') })
      kit.button(gg, W - 60, y + 24, 48, 48, 'v')
    end
    gg:line(12, y + ROW - 2, W - 12, y + ROW - 2)
  end
  if view and view.more then
    gg:text(12, H - BTN - 8 - 26, 'More than ' .. MAX_RESULTS .. ' found: add a word.', { font = F('small') })
  end
  draw_pager(gg, page, pages(all, per))
  want_covers()
end

------------------------------------------------------------------ search over all links

local MAX_ALL = 300

-- every listed link searched in turn, one link per step (each step its own time allowance, and
-- "Searching…" is drawn first); a list without the folder index is left out: searching it would be
-- slow, and opening the link once lists it again with the index. Each result keeps its link.
local all_gen = 0
local function run_all_search(q)
  all_gen = all_gen + 1
  local my = all_gen
  local types = links.types(settings().types)
  local todo = {}
  for _, it in ipairs(entries_of(nil)) do
    if supported(it.e.service) then todo[#todo + 1] = it.e end
  end
  gview = { results = {}, more = false, skipped = 0, old = 0, searching = true, done = 0, total = #todo }
  gpage = 1
  local i = 0
  local function step()
    if my ~= all_gen or not gview then return end
    i = i + 1
    local e = todo[i]
    if not e then gview.searching = false; kit.refresh(); return end
    pcall(function() ctx.budget:extend() end)
    local key = store.key(e.url)
    if not store.count(ctx, key) then gview.skipped = gview.skipped + 1
    elseif not store.dirs_file(ctx, key) then gview.old = gview.old + 1
    elseif #gview.results >= MAX_ALL then gview.more = true
    else
      local ok, err = pcall(function()
        local res, m = browse.search(ctx, key, q, MAX_ALL - #gview.results, types, nil)
        for _, r in ipairs(res) do r.entry, r.lkey = e, key; gview.results[#gview.results + 1] = r end
        if m then gview.more = true end
      end)
      if not ok then ERR = tostring(err) end
    end
    gview.done = i
    kit.refresh()
    ctx:after(1, step)
  end
  ctx:after(1, step)
end

local function all_layout()
  local box_y = HEAD + 8
  local y0 = box_y + BTN + 58
  local per = (H - y0 - BTN - 16) // ROW
  return box_y, y0, per
end

local function all_visible()
  local _, _, per = all_layout()
  local out = {}
  for i = 1, per do
    local r = gview and gview.results[(gpage - 1) * per + i]
    if not r then break end
    out[#out + 1] = r
  end
  return out
end

local function folder_label(r)
  local d = r.dir or '/'
  return r.entry.title .. (d == '/' and '' or (' › ' .. d:gsub('^/', ''):gsub('/', ' › ')))
end

local function draw_all(gg)
  draw_head(gg, 'Search all links', true)
  local box_y, y0, per = all_layout()
  gg:rect(12, box_y, W - 24, BTN)
  gg:text(24, box_y + 12, kit.short(gquery, 34), { font = F('medium') })
  gg:text(W - 48, box_y + 12, 'X', { font = F('medium') })
  local n = gview and #gview.results or 0
  local info = (gview and gview.more) and ('More than ' .. n .. ' found: add a word.') or plural(n, 'file') .. ' found'
  if gview and gview.searching then
    info = 'Searching… ' .. gview.done .. ' of ' .. plural(gview.total, 'link') .. ', ' .. plural(n, 'file') .. ' so far'
  end
  if gview and gview.skipped > 0 then
    info = info .. ' · ' .. plural(gview.skipped, 'link') .. ' not listed yet'
  end
  if gview and gview.old > 0 then
    info = info .. ' · ' .. plural(gview.old, 'link') .. ' to open once'
  end
  for i, l in ipairs(kit.wrap(info, 'small', W - 24)) do
    if i > 2 then break end
    gg:text(12, box_y + BTN + 4 + (i - 1) * 24, l, { font = F('small') })
  end
  for i, r in ipairs(all_visible()) do
    local y = y0 + (i - 1) * ROW
    draw_cover_box(gg, 12, y + 6, 60, 84, r, nil)
    gg:text(84, y + 6, kit.short(r.name, 30), { font = F('small') })
    gg:text(84, y + 30, kit.short(folder_label(r), 34), { font = F('small') })
    local st2 = download.state(r.path)
    local sub = ((r.size or 0) > 0) and size_text(r.size) or ''
    if st2 then sub = row_status(r) or sub end
    gg:text(84, y + 56, kit.short(sub, 32), { font = F('small') })
    kit.button(gg, W - 60, y + 24, 48, 48, 'v')
    gg:line(12, y + ROW - 2, W - 12, y + ROW - 2)
  end
  draw_pager(gg, gpage, pages(n, per))
end

------------------------------------------------------------------ a file's page

local function draw_file(gg)
  draw_head(gg, 'File', true)
  local img = covers.page_image()
  local cy = HEAD + 16
  if img then
    gg:image(img, (W - (img.width or 300)) // 2, cy)
    cy = cy + (img.height or 420) + 16
  else
    draw_cover_box(gg, (W - 200) // 2, cy, 200, 280, file, nil)
    cy = cy + 296
  end
  for i, l in ipairs(kit.wrap(file.name, 'medium', W - 24)) do
    if i > 3 then break end
    gg:text(12, cy, l, { font = F('medium') }); cy = cy + 30
  end
  local d = select(1, browse.split(file.path))
  local where = d == '/' and cur.entry.title or (cur.entry.title .. d)
  local fsize = (file.size or 0) > 0 and file.size or ((download.state(file.path) or {}).size or 0)
  gg:text(12, cy + 4, (fsize > 0 and (size_text(fsize) .. ' · ') or '') .. ext_of(file.name), { font = F('small') })
  gg:text(12, cy + 30, kit.short(where, 46), { font = F('small') })
  local s = download.state(file.path)
  local label = 'Download'
  if s and s.status == 'queued' then label = 'Waiting…'
  elseif s and s.status == 'running' then
    label = ((file.size or 0) == 0 and (s.size or 0) == 0) and ('Downloading ' .. size_text(s.bytes or 0))
      or ('Downloading ' .. (s.pct or 0) .. '%')
  elseif s and s.status == 'done' then
    gg:text(12, cy + 60, kit.short('Saved to ' .. (s.saved_path or ''), 46), { font = F('small') })
    label = 'Download again'
  elseif s and s.status == 'error' then
    for i, l in ipairs(kit.wrap(words(s.err), 'small', W - 24)) do gg:text(12, cy + 60 + (i - 1) * 24, l, { font = F('small') }) end
    label = 'Try again'
  end
  kit.button(gg, 12, H - BTN - 8, W - 24, BTN, label)
end

------------------------------------------------------------------ settings, add, listing

local FOLDERS = { 'Downloads', 'Documents', 'Public' }
local COVERS = { { 'off', 'Off' }, { 'folders', 'Folders' }, { 'search', 'Search' }, { 'all', 'Both' } }

local function settings_layout()
  local top = HEAD + 12 + BTN + 50
  return { add_y = HEAD + 12, folders_y = top, sub_y = top + BTN + 60, covers_y = top + 2 * (BTN + 60),
    types_y = top + 3 * (BTN + 60) }
end

-- a choice is a plain value or { value, label }; the value may be false, so no and/or idiom here
local function value_of(it) if type(it) == 'table' then return it[1] end return it end
local function label_of(it) if type(it) == 'table' then return it[2] end return it end

local function draw_choice(gg, y, items, current)
  local n = #items
  local w = (W - 24 - (n - 1) * 8) // n
  for i, it in ipairs(items) do
    local label, id = label_of(it), value_of(it)
    kit.button(gg, 12 + (i - 1) * (w + 8), y, w, BTN, label, { line_width = id == current and 5 or 1, font = 'small' })
  end
end

local function choice_at(x, y, by, items)
  if y < by or y >= by + BTN then return nil end
  local n = #items
  local w = (W - 24 - (n - 1) * 8) // n
  local i = (x - 12) // (w + 8) + 1
  if i >= 1 and i <= n then return value_of(items[i]) end
end

local function draw_settings(gg)
  draw_head(gg, 'Settings', true)
  local L = settings_layout()
  local s = settings()
  kit.button(gg, 12, L.add_y, W - 24, BTN, 'Add link')
  gg:text(12, L.folders_y - 30, 'Save files to', { font = F('small') })
  draw_choice(gg, L.folders_y, FOLDERS, s.folder)
  gg:text(12, L.sub_y - 30, 'A folder for each link', { font = F('small') })
  draw_choice(gg, L.sub_y, { { true, 'On' }, { false, 'Off' } }, s.subfolder)
  gg:text(12, L.covers_y - 30, 'Covers in lists', { font = F('small') })
  draw_choice(gg, L.covers_y, COVERS, s.covers)
  gg:text(12, L.types_y - 30, 'File types (comma-separated, empty = all)', { font = F('small') })
  gg:rect(12, L.types_y, W - 24, BTN)
  gg:text(24, L.types_y + 12, s.types ~= '' and kit.short(s.types, 40) or 'All file types', { font = F('small') })
  local y = L.types_y + BTN + 30
  local notes = {
    'Covers in search results may cost one more request each.',
    'Links are kept in ' .. ctx.files.path .. '/' .. LINKS .. ', one per line: yandex = Title | link',
  }
  for _, p in ipairs(notes) do
    for _, l in ipairs(kit.wrap(p, 'small', W - 24)) do gg:text(12, y, l, { font = F('small') }); y = y + 24 end
    y = y + 10
  end
end

local function add_layout()
  return { svc_y = HEAD + 50, title_y = HEAD + 50 + BTN + 60, url_y = HEAD + 50 + 2 * (BTN + 60),
    user_y = HEAD + 50 + 3 * (BTN + 60), pass_y = HEAD + 50 + 4 * (BTN + 60) }
end

local function draw_add(gg)
  draw_head(gg, 'Add link', true)
  local A = add_layout()
  gg:text(12, A.svc_y - 30, 'Service', { font = F('small') })
  local svc = {}
  for _, s in ipairs(SERVICES) do svc[#svc + 1] = { s.id, s.name } end
  draw_choice(gg, A.svc_y, svc, add.service)
  gg:text(12, A.title_y - 30, 'Title', { font = F('small') })
  gg:rect(12, A.title_y, W - 24, BTN)
  gg:text(24, A.title_y + 12, add.title ~= '' and kit.short(add.title, 40) or 'Tap to type a title', { font = F('small') })
  gg:text(12, A.url_y - 30, 'Link', { font = F('small') })
  gg:rect(12, A.url_y, W - 24, BTN)
  gg:text(24, A.url_y + 12, add.url ~= '' and kit.short(add.url, 40) or 'Tap to type the link', { font = F('small') })
  if add.service == 'webdav' then
    gg:text(12, A.user_y - 30, 'User (empty for a public folder)', { font = F('small') })
    gg:rect(12, A.user_y, W - 24, BTN)
    gg:text(24, A.user_y + 12, add.user ~= '' and kit.short(add.user, 40) or 'Tap to type the user', { font = F('small') })
    gg:text(12, A.pass_y - 30, 'Password (an app password is best)', { font = F('small') })
    gg:rect(12, A.pass_y, W - 24, BTN)
    gg:text(24, A.pass_y + 12, add.password ~= '' and string.rep('*', math.min(#add.password, 16)) or 'Tap to type the password', { font = F('small') })
  end
  kit.button(gg, 12, H - BTN - 8, W - 24, BTN, add.checking and 'Checking…' or 'Check and save')
end

local function draw_listing(gg)
  draw_head(gg, cur and cur.entry.title or 'Listing', false)
  gg:text(12, HEAD + 40, 'Listing the link…', { font = F('medium') })
  gg:text(12, HEAD + 80, plural(crawl_n, 'file') .. ' so far', { font = F('small') })
  for i, l in ipairs(kit.wrap('This happens once; search and folders then work without the network. Refresh lists again.', 'small', W - 24)) do
    gg:text(12, HEAD + 120 + (i - 1) * 24, l, { font = F('small') })
  end
  kit.button(gg, 12, H - BTN - 8, W - 24, BTN, 'Cancel')
end

------------------------------------------------------------------ actions

local function open_link(entry)
  if not supported(entry.service) then say(service_name(entry.service) .. ' links are not supported yet.'); return end
  cur = { entry = entry, key = store.key(entry.url) }
  local s = st()
  s.service, s.last = entry.service, entry.url
  save_state()
  dir, query = '/', ''
  if store.count(ctx, cur.key) and store.dirs_file(ctx, cur.key) then
    load_view()
    screen = 'link'
    return
  end
  -- list it now
  covers.release_all()
  crawl_n = 0
  screen = 'listing'
  crawl = SVC[entry.service].crawl(ctx, entry.url, cur.key, function(n) crawl_n = n; kit.refresh() end, function(ok, err, n, skipped)
    crawl = nil
    if ok then
      load_view()
      screen = 'link'
      say('Listed: ' .. plural(n or 0, 'file') .. '.' .. ((skipped or 0) > 0 and (' ' .. plural(skipped, 'folder') .. ' too deep to list.') or ''))
    else
      if store.count(ctx, cur.key) then load_view(); screen = 'link' else screen = 'links' end
      say(words(err))
    end
    kit.refresh()
  end, entry)
end

local function refresh_link()
  if download.busy() then say('Refresh after the downloads finish.'); return end
  local entry = cur.entry
  covers.release_all()
  crawl_n = 0
  screen = 'listing'
  crawl = SVC[entry.service].crawl(ctx, entry.url, cur.key, function(n) crawl_n = n; kit.refresh() end, function(ok, err, n)
    crawl = nil
    dir, query = '/', ''
    if store.count(ctx, cur.key) then load_view(); screen = 'link' else screen = 'links' end
    say(ok and ('Listed again: ' .. plural(n or 0, 'file') .. '.') or (words(err) .. ' The old list is kept.'))
    kit.refresh()
  end, entry)
end

local function remove_link(it)
  kit.show({ title = 'Remove ' .. kit.short(it.e.title, 24) .. '?', lines = { 'The link and its list leave the reader. Downloaded files stay.' },
    rows = { { { 'Remove', function()
      kit.close()
      local key = store.key(it.e.url)
      if write_links(links.remove(parsed, it.index)) then
        local still = false
        for _, e in ipairs(parsed.entries) do if e.url == it.e.url then still = true end end
        if not still then store.remove(ctx, key); covers.forget_cache() end
        say('Removed.')
      end
    end }, { 'Cancel', function() kit.close() end } } },
    cancel = function() kit.close() end })
end

local function links_menu(it)
  kit.show({ title = kit.short(it.e.title, 30), rows = {
    { { 'Refresh', function() kit.close(); open_link(it.e); if screen == 'link' then refresh_link() end end },
      { 'Remove', function() kit.close(); remove_link(it) end } },
    { { 'Cancel', function() kit.close() end } },
  }, cancel = function() kit.close() end })
end

-- s cut to at most n bytes on a character boundary
local function clip(s, n)
  s = tostring(s or '')
  if #s <= n then return s end
  local cut = n
  while cut > 0 and (s:byte(cut + 1) or 0) >= 0x80 and (s:byte(cut + 1) or 0) < 0xC0 do cut = cut - 1 end
  return s:sub(1, cut)
end

-- the system keyboard; the reader takes max_bytes 1..256 and a title of at most 64 bytes, and opens
-- nothing otherwise
local INPUT_MAX = 256
local function ask_text(title, value, fn, secret)
  local ok, res, err = pcall(function()
    return ctx.input:text({ title = clip(title, 64), text = clip(value, INPUT_MAX), max_bytes = INPUT_MAX, secret = secret or nil }, function(_c, s)
      if s then
        local ok2, e = pcall(fn, s)
        if not ok2 then ERR = tostring(e) end
      end
      kit.refresh()
    end)
  end)
  if not ok then say('The keyboard did not open: ' .. tostring(res))
  elseif res == nil and err then say('The keyboard did not open (' .. tostring(err) .. ').') end
end

local function check_and_save()
  local title = add.title:gsub('^%s+', ''):gsub('%s+$', ''):gsub('[|\r\n]', ' ')
  local url = add.url:gsub('%s', '')
  if title == '' then say('Type a title first.'); return end
  if not url:match('^https?://') then say('The link must start with https://'); return end
  if add.service ~= 'webdav' and links.service_of(url) ~= add.service then say('This is not a ' .. service_name(add.service) .. ' link.'); return end
  local user = add.service == 'webdav' and add.user:gsub('[|;\r\n]', '') or nil
  local password = add.service == 'webdav' and add.password:gsub('[|\r\n]', '') or nil
  if user == '' then user, password = nil, nil end
  add.checking = true
  SVC[add.service].check(ctx, url, function(ok, e)
    add.checking = false
    if not ok then say(words(e)); kit.refresh(); return end
    if write_links(links.add(parsed, add.service, title, url, user, password)) then
      service = add.service
      add.title, add.url, add.user, add.password = '', '', '', ''
      screen = 'links'
      say('Added ' .. title .. '.')
    end
    kit.refresh()
  end, { url = url, user = user, password = password })
end

local function start_download(r)
  local d = download.state(r.path)
  if d and (d.status == 'queued' or d.status == 'running') then return end
  local s = settings()
  download.enqueue(ctx, { key = cur.key, link = cur.entry.url, service = cur.entry.service, id = r.id,
    user = cur.entry.user, password = cur.entry.password,
    title = cur.entry.title, path = r.path,
    name = r.name, size = r.size }, { folder = s.folder, subfolder = s.subfolder })
end

local function open_file(r)
  file = r
  file_from = screen == 'all' and 'all' or 'link'
  screen = 'file'
  covers.page(ctx, cur.entry.url, cur.key, r, cur.entry.service)
end

local function leave_file()
  covers.page_done()
  file = nil
  screen = file_from
  shown_key = nil
end

local function back()
  if kit.modal() then kit.close(); return true end
  if screen == 'file' then leave_file(); return true end
  if screen == 'all' then screen = 'links'; gview = nil; return true end
  if screen == 'link' then
    if query ~= '' then query = ''; load_view(); return true end
    if dir ~= '/' then dir = dir:match('^(.*)/[^/]*$'); if dir == '' then dir = '/' end; load_view(); return true end
    covers.release_all()
    shown_key = nil
    screen = 'links'
    return true
  end
  if screen == 'listing' then
    if crawl then crawl:cancel(); crawl = nil end
    screen = 'links'
    return true
  end
  if screen == 'add' then screen = 'settings'; return true end
  if screen == 'settings' then screen = 'links'; return true end
  return false
end

local function turn(d)
  if screen == 'links' then
    local _, per = links_layout()
    lpage = math.max(1, math.min(pages(#entries_of(nil), per), lpage + d))
  elseif screen == 'link' then
    local _, _, per = link_layout()
    page = math.max(1, math.min(pages(nrows(), per), page + d))
  elseif screen == 'all' and gview then
    local _, _, per = all_layout()
    gpage = math.max(1, math.min(pages(#gview.results, per), gpage + d))
  end
end

local function tap(x, y)
  if kit.modal() then kit.tap_modal(x, y); return end
  if y < HEAD and x < 60 and (screen ~= 'links' and screen ~= 'listing') then back(); return end
  if screen == 'links' then
    if y < HEAD and x > W - 140 then screen = 'settings'; return end
    if y >= H - BTN - 8 then
      local _, per = links_layout()
      if pages(#entries_of(nil), per) > 1 then
        if x < 100 then turn(-1) elseif x > W - 100 then turn(1) end
      end
      return
    end
    local _, _, box_y = links_layout()
    if y >= box_y and y < box_y + BTN then
      ask_text('Search all links', gquery, function(q)
        gquery = q:gsub('^%s+', ''):gsub('%s+$', '')
        if gquery == '' then return end
        run_all_search(gquery)
        screen = 'all'
      end)
      return
    end
    local it = links_row_at(x, y)
    if it then open_link(it.e) end
  elseif screen == 'all' then
    local box_y, y0, per = all_layout()
    if y >= box_y and y < box_y + BTN then
      if x > W - 70 then back(); return end
      ask_text('Search all links', gquery, function(q)
        gquery = q:gsub('^%s+', ''):gsub('%s+$', '')
        if gquery == '' then back(); return end
        run_all_search(gquery)
      end)
      return
    end
    if y >= H - BTN - 8 and gview and pages(#gview.results, per) > 1 then
      if x < 100 then turn(-1) elseif x > W - 100 then turn(1) end
      return
    end
    if y >= y0 and y < y0 + per * ROW then
      local r = all_visible()[(y - y0) // ROW + 1]
      if not r then return end
      cur = { entry = r.entry, key = r.lkey }
      if x >= W - 64 then start_download(r) else open_file(r) end
    end
  elseif screen == 'link' then
    if y < HEAD and x > W - 120 then refresh_link(); return end
    local box_y, y0, per = link_layout()
    if y >= box_y and y < box_y + BTN then
      if query ~= '' and x > W - 70 then query = ''; load_view(); return end
      ask_text('Search ' .. cur.entry.title, query, function(s)
        query = s:gsub('^%s+', ''):gsub('%s+$', '')
        load_view()
      end)
      return
    end
    if y >= H - BTN - 8 and pages(nrows(), per) > 1 then
      if x < 100 then turn(-1) elseif x > W - 100 then turn(1) end
      return
    end
    if y >= y0 and y < y0 + per * ROW then
      local r = visible()[(y - y0) // ROW + 1]
      if not r then return end
      if r.is_dir then dir = r.path; load_view(); return end
      if x >= W - 64 then start_download(r) else open_file(r) end
    end
  elseif screen == 'file' then
    if y >= H - BTN - 8 then
      local s = download.state(file.path)
      if not s or s.status == 'done' or s.status == 'error' then start_download(file) end
    end
  elseif screen == 'settings' then
    local L = settings_layout()
    local s = st()
    if inside(x, y, 12, L.add_y, W - 24, BTN) then
      add.service = supported(s.service or '') and s.service or 'yandex'
      screen = 'add'
      return
    end
    local f = choice_at(x, y, L.folders_y, FOLDERS)
    if f then s.folder = f end
    local sub = choice_at(x, y, L.sub_y, { { true, 'On' }, { false, 'Off' } })
    if sub ~= nil then s.subfolder = sub end
    local c = choice_at(x, y, L.covers_y, COVERS)
    if c then s.covers = c end
    if inside(x, y, 12, L.types_y, W - 24, BTN) then
      ask_text('File types, e.g. epub,pdf,txt', s.types or '', function(v)
        local _, norm = links.types(v)
        st().types = norm
        save_state()
      end)
    end
    save_state()
  elseif screen == 'add' then
    local A = add_layout()
    local svc = {}
    for _, s in ipairs(SERVICES) do svc[#svc + 1] = { s.id, s.name } end
    local c = choice_at(x, y, A.svc_y, svc)
    if c then add.service = c; return end
    if inside(x, y, 12, A.title_y, W - 24, BTN) then ask_text('Title', add.title, function(s) add.title = s end); return end
    if inside(x, y, 12, A.url_y, W - 24, BTN) then ask_text('Link', add.url, function(s) add.url = s end); return end
    if add.service == 'webdav' and inside(x, y, 12, A.user_y, W - 24, BTN) then
      ask_text('User', add.user, function(s) add.user = s end); return
    end
    if add.service == 'webdav' and inside(x, y, 12, A.pass_y, W - 24, BTN) then
      ask_text('Password', '', function(s) add.password = s end, true); return
    end
    if y >= H - BTN - 8 and not add.checking then check_and_save() end
  elseif screen == 'listing' then
    if y >= H - BTN - 8 then back() end
  end
end

------------------------------------------------------------------ lifecycle

function on_load()
  local ok, e = pcall(function()
    pcall(function() W, H = tonumber(ctx.screen.width) or 480, tonumber(ctx.screen.height) or 800 end)
    kit.W, kit.H = W, H
    load_links()
    service = st().service or 'yandex'
    download.on_change(function() kit.refresh() end)
    covers.on_change(function() kit.refresh() end)
  end)
  if not ok then ERR = tostring(e) end
end

function on_draw(_c, gg)
  if not gg then return end
  local ok, e = pcall(function()
    gg:clear(0)
    if screen == 'links' then draw_links(gg)
    elseif screen == 'link' then draw_link(gg)
    elseif screen == 'file' then draw_file(gg)
    elseif screen == 'settings' then draw_settings(gg)
    elseif screen == 'add' then draw_add(gg)
    elseif screen == 'listing' then draw_listing(gg)
    elseif screen == 'all' then draw_all(gg) end
    draw_msg(gg)
    if kit.modal() then kit.draw_modal(gg) end
  end)
  if not ok then ERR = tostring(e) end
  if ERR then gg:text(12, H - 30, kit.short('ERR ' .. ERR, 46), { font = F('small') }) end
end

function on_input(_c, ev)
  local handled = true
  local ok, e = pcall(function()
    if type(ev) ~= 'table' then return end
    if ev.type == 'pointer' then
      local x, y = tonumber(ev.x) or 0, tonumber(ev.y) or 0
      if ev.phase == 'down' then down = { x = x, y = y }; held = false
      elseif ev.phase == 'hold' then
        if screen == 'links' and not kit.modal() then
          local it = links_row_at(x, y)
          if it then held = true; links_menu(it) end
        end
      elseif ev.phase == 'up' and held then held = false; down = nil
      elseif ev.phase == 'up' then
        local dx = x - (tonumber(ev.down_x) or (down and down.x) or x)
        local dy = y - (tonumber(ev.down_y) or (down and down.y) or y)
        down = nil
        if not kit.modal() and math.abs(dx) > 60 and math.abs(dx) > 2 * math.abs(dy) then turn(dx < 0 and 1 or -1)
        elseif math.abs(dx) <= 20 and math.abs(dy) <= 20 then tap(x, y) end
      end
    elseif ev.type == 'key' and ev.key == 'back' then
      if ev.phase ~= 'up' and ev.phase ~= nil then return end
      handled = back()
    elseif ev.type == 'key' and kit.key_accepted(ev) then
      if ev.key == 'right' or ev.key == 'down' then turn(1) elseif ev.key == 'left' or ev.key == 'up' then turn(-1) end
    end
  end)
  if not ok then ERR = tostring(e) end
  kit.refresh()
  return handled
end

function on_leave()
  pcall(function() download.cancel_all(ctx) end)
  pcall(function() if crawl then crawl:cancel(); crawl = nil end end)
  pcall(function() covers.release_all() end)
end

if rawget(_G, '__TEST') then
  __TEST.mods = { fold = require('fold'), links = links, yandex = yandex, gdrive = gdrive, webdav = webdav, store = store, browse = browse, download = download, covers = covers }
  __TEST.api = {
    state = function() return { screen = screen, dir = dir, query = query, service = service, msg = msg,
      modal = kit.modal() and kit.modal().title or nil, file = file and file.path or nil, err = ERR,
      cur = cur and cur.entry.title or nil, rows = nrows() } end,
  }
end

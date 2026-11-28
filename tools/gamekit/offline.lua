-- Offline articles for the reading apps (Instapaper, wallabag, Readwise): articles the user keeps
-- on the card to read without Wi-Fi, the long-press boxes that keep and delete them (Download
-- newest 5 / 10 / 20, Delete read / Delete all), and the Archive / Star / move requests that
-- could not go out for want of network. The app hands over what differs in E:
--
--   read(name), write(name, s), remove(name)   private files (the app's cache helpers)
--   pre()                    a file-name prefix per account ('' with one account)
--   encode(a), decode(raw)   the converted article <-> its file (the app's art_encode / art_decode)
--   row_meta(it)             a list row's second line (from it.day, it.progress, it.liked ...)
--   copy(item)               the recently opened copy of item, decoded, or nil
--   fetch(item, done)        the article from the service: done(a) or done(nil, err)
--   list(kind, id, n, done)  the newest n items of a list: done(items) or done(nil, err)
--   send(act, id, done)      a queued action ('archive', 'star', or the app's own): done(err)
--   wait(err)                optional: seconds to wait before trying again (a rate limit), or nil
--   extra_out(item), extra_in(it, s)   optional: app fields kept in the index, as one string
--   note(s), refresh(), short(s, n), wide(n), fit(s, font, w), dims() (W, H)
--
-- Files (with pre()): offline.txt, one tab-separated line per article, newest first (id,
-- progress, starred, day, site, link, title, description, extra), o<id>.txt each (encode), and
-- actions.txt ("<act> <id>" lines).

local O = {}
O.MAX = 200                    -- the app has 512 private files; the recently opened copies take 100
O.READ_AT = 0.95               -- progress from which a kept article counts as read

function O.new(E)
  local M = { MAX = O.MAX, READ_AT = O.READ_AT }
  local cache = nil            -- { pre, items }
  local IDX, ACTIONS = 'offline.txt', 'actions.txt'

  local function clean(v) return (tostring(v or ''):gsub('[\t\n\r]', ' ')) end
  function M.file(id) return E.pre() .. 'o' .. tostring(id) .. '.txt' end

  local function meta(it) it.feed = it.feed or it.host; it.date = E.row_meta(it) end

  function M.items()
    if cache and cache.pre == E.pre() then return cache.items end
    local items = {}
    for line in (E.read(E.pre() .. IDX) or ''):gmatch('[^\n]+') do
      local f = {}
      for v in (line .. '\t'):gmatch('([^\t]*)\t') do f[#f + 1] = v end
      if f[1] and f[1] ~= '' then
        local it = { id = f[1], progress = tonumber(f[2]) or 0, liked = f[3] == '1', day = f[4] or '', host = f[5] or '',
                     url = (f[6] or '') ~= '' and f[6] or nil, title = (f[7] or '') ~= '' and f[7] or '(untitled)',
                     excerpt = f[8] or '', read = true }
        if E.extra_in then E.extra_in(it, f[9] or '') end
        meta(it)
        items[#items + 1] = it
      end
    end
    cache = { pre = E.pre(), items = items }
    return items
  end

  function M.write()
    local lines = {}
    for _, it in ipairs(M.items()) do
      lines[#lines + 1] = table.concat({ it.id, string.format('%g', it.progress or 0), it.liked and '1' or '0', clean(it.day),
        clean(it.host), clean(it.url), clean(it.title), clean(it.excerpt):sub(1, 400),
        E.extra_out and clean(E.extra_out(it)) or '' }, '\t')
    end
    E.write(E.pre() .. IDX, table.concat(lines, '\n'))
  end

  function M.find(id)
    id = tostring(id)
    for i, it in ipairs(M.items()) do if it.id == id then return it, i end end
    return nil
  end
  function M.has(id) return M.find(id) ~= nil end
  function M.count() return #M.items() end

  -- the kept article, decoded, or nil
  function M.article(id)
    if not M.has(id) then return nil end
    return E.decode(E.read(M.file(id)))
  end

  -- a: the converted article; the index keeps a copy of the list item
  function M.save(item, a)
    local id = tostring(item.id)
    E.write(M.file(id), E.encode(a))
    local _, i = M.find(id)
    if i then table.remove(M.items(), i) end
    local it = { id = id, progress = item.progress or 0, liked = item.liked and true or false, day = item.day or '',
                 host = item.host or item.feed or '', url = item.url, title = item.title or '', excerpt = item.excerpt or '', read = true }
    if E.extra_in and E.extra_out then E.extra_in(it, clean(E.extra_out(item))) end
    meta(it)
    table.insert(M.items(), 1, it)
    M.write()
  end

  function M.remove(id)
    local _, i = M.find(id)
    if not i then return end
    table.remove(M.items(), i)
    E.remove(M.file(id))
    M.write()
  end

  -- read_only: only those read to the end; returns how many went
  function M.delete(read_only)
    local keep, n = {}, 0
    for _, it in ipairs(M.items()) do
      if not read_only or (it.progress or 0) >= O.READ_AT then E.remove(M.file(it.id)); n = n + 1
      else keep[#keep + 1] = it end
    end
    cache.items = keep
    M.write()
    return n
  end
  function M.read_count()
    local n = 0
    for _, it in ipairs(M.items()) do if (it.progress or 0) >= O.READ_AT then n = n + 1 end end
    return n
  end

  -- progress or star changed; defer: the caller writes once after several (M.write); returns
  -- whether it changed
  function M.update(id, progress, liked, defer)
    local it = M.find(id)
    if not it then return false end
    local changed = false
    if progress and progress ~= it.progress then it.progress = progress; changed = true end
    if liked ~= nil and liked ~= it.liked then it.liked = liked; changed = true end
    if changed then meta(it); if not defer then M.write() end end
    return changed
  end

  -- copies for the list screen: the article screen changes its item, and M.update must still
  -- see the difference
  function M.rows()
    local out = {}
    for i, it in ipairs(M.items()) do
      local c = {}
      for k, v in pairs(it) do c[k] = v end
      out[i] = c
    end
    return out
  end

  -- keep one article: the recently opened copy when there is one, else the service's text;
  -- done(true) or done(nil, err)
  function M.keep(item, done)
    local id = tostring(item.id)
    if M.has(id) then done(true); return end
    if M.count() >= O.MAX then done(nil, 'offline list is full (' .. O.MAX .. ')'); return end
    local copy = E.copy(item)
    if copy then M.save(item, copy); done(true); return end
    E.fetch(item, function(a, err)
      if not a then done(nil, err); return end
      M.save(item, a)
      done(true)
    end)
  end

  ---------------------------------------------------------------- actions without network

  -- an error from the network, not from the service: worth trying again later
  function M.net_error(err)
    err = tostring(err or '')
    return not (err:match('^HTTP') or err:match('^token') or err:match('^bad json') or err:match('rejected')
      or err:match('refused') or err:match('^sign') or err:match('did not take') or err:match('^no access')
      or err:match('^set the'))
  end

  -- an error that every article would get (the token, out of credits, too many requests, the
  -- list full): a download stops there; any other is about that one article
  function M.repeats(err)
    err = tostring(err or '')
    return err:match('^token') or err:match('rejected') or err:match('refused') or err:match('^sign')
      or err:match('^no access') or err:match('^set the') or err:match('^HTTP 40[123]') or err:match('^HTTP 429')
      or err:match('too many') or err:match('is full') or false
  end

  local function actions_read()
    local t = {}
    for line in (E.read(E.pre() .. ACTIONS) or ''):gmatch('[^\n]+') do
      if line:match('^[%w_]+ %S+$') then t[#t + 1] = line end
    end
    return t
  end
  local function actions_drop(line)
    local out = {}
    for _, l in ipairs(actions_read()) do if l ~= line then out[#out + 1] = l end end
    E.write(E.pre() .. ACTIONS, table.concat(out, '\n'))
  end
  function M.queue(act, id)
    local t = actions_read()
    local line = act .. ' ' .. tostring(id)
    for _, l in ipairs(t) do if l == line then return end end
    t[#t + 1] = line
    E.write(E.pre() .. ACTIONS, table.concat(t, '\n'))
  end
  function M.queued() return actions_read() end

  -- at the next start: each leaves the file once the service answered (refused ones too: trying
  -- again would not help); a network failure keeps it
  function M.send_queued()
    for _, line in ipairs(actions_read()) do
      local act, id = line:match('^([%w_]+) (%S+)$')
      E.send(act, id, function(err)
        if err and M.net_error(err) then return end
        actions_drop(line)
      end)
    end
  end

  ---------------------------------------------------------------- long-press boxes

  local choice = nil           -- { title, lines, btns = { {label, fn, again, armed} } }
  local dl = nil               -- { title, items, i, total, saved, had, err, stop, done, waits }

  function M.active() return choice ~= nil end
  function M.close() choice, dl = nil, nil end

  local function later(ms, fn)                 -- the next step in a callback of its own (time limit)
    if not pcall(function() ctx:after(ms, function() fn() end) end) then fn() end
  end

  local function dl_view()
    if dl.done then
      local lines = { 'Saved ' .. dl.saved .. ' new, ' .. dl.had .. ' already offline.' }
      if dl.failed > 0 then
        lines[#lines + 1] = dl.failed .. ' could not be saved' .. (dl.fail_err and '; the last one:' or ' (no connection).')
        if dl.fail_err then lines[#lines + 1] = E.short(dl.fail_err, E.wide(44)) end
      end
      if (dl.lists_failed or 0) > 0 and dl.list_err then
        lines[#lines + 1] = dl.lists_failed .. ' of the lists could not be loaded; the last one:'
        lines[#lines + 1] = E.short(dl.list_err, E.wide(44))
      end
      if dl.err then lines[#lines + 1] = E.short(dl.err, E.wide(44)) end
      choice = { title = dl.title, lines = lines, btns = { { label = 'Close', fn = M.close } } }
      return
    end
    local line = dl.stop and 'Stopping after this one...'
      or dl.waiting and ('Waiting ' .. dl.waiting .. ' s (the service asks to slow down)...')
      or (dl.items and ('Downloading ' .. math.max(1, dl.i) .. ' / ' .. dl.total) or (dl.jobs and dl.jobs > 1 and ('Asking for the lists: ' .. dl.j .. ' / ' .. dl.jobs) or 'Asking for the list...'))
    choice = { title = dl.title, lines = { line }, btns = { { label = 'Stop', fn = function() dl.stop = true; dl_view() end } } }
  end

  -- A failure: a rate limit waits and tries again (E.wait); an error every article would get
  -- (M.repeats) stops the download and says why; a network hiccup is tried once more; then, or
  -- for an error of that article alone (Instapaper's "parsed content unavailable"), the article is
  -- skipped and the rest go on.
  local dl_next
  local function dl_one(it, retried)
    dl_view()
    M.keep(it, function(ok, err)
      if not dl then return end
      if ok then dl.saved = dl.saved + 1; later(1, dl_next); return end
      local wait = not dl.stop and E.wait and E.wait(err)
      if wait and dl.waits < 5 then
        dl.waits, dl.waiting = dl.waits + 1, wait
        dl_view(); E.refresh()
        later(wait * 1000, function() if dl then dl.waiting = nil; dl_one(it, retried) end end)
        return
      end
      if wait or M.repeats(err) then dl.err = err; dl.stop = true; later(1, dl_next); return end
      local net = M.net_error(err)
      if net and not retried and not dl.stop then later(1, function() if dl then dl_one(it, true) end end); return end
      dl.failed = dl.failed + 1
      if not net then dl.fail_err = err end
      later(1, dl_next)
    end)
  end
  dl_next = function()
    if not dl then return end
    if dl.stop or dl.i >= dl.total then dl.done = true; dl_view(); E.refresh(); return end
    dl.i = dl.i + 1
    local it = dl.items[dl.i]
    if M.has(it.id) then dl.had = dl.had + 1; return dl_next() end
    dl_one(it)
  end

  -- the newest n of each list in jobs ({ {kind=, id=} ... }, as the app names them), those not
  -- kept yet, one by one. A list that cannot be loaded is counted and the next goes on, unless its
  -- error is one every list would get (M.repeats).
  function M.download_many(title, jobs, n)
    dl = { title = 'Offline: ' .. title, items = nil, i = 0, total = 0, saved = 0, had = 0, failed = 0, waits = 0, lists_failed = 0 }
    dl_view()
    local got, seen, j = {}, {}, 0
    local ask
    local function step()
      if not dl then return end
      j = j + 1
      if dl.stop or j > #jobs then
        dl.items, dl.total = got, #got

        dl_next()
        return
      end
      dl.j, dl.jobs = j, #jobs
      ask(jobs[j])
    end
    ask = function(job)
      E.list(job.kind, job.id, n, function(items, err)
        if not dl then return end
        local wait = not items and not dl.stop and E.wait and E.wait(err)
        if wait and dl.waits < 5 then              -- a rate limit: wait, then ask again
          dl.waits, dl.waiting = dl.waits + 1, wait
          dl_view(); E.refresh()
          later(wait * 1000, function() if dl then dl.waiting = nil; dl_view(); ask(job) end end)
          return
        end
        if not items then
          if wait or M.repeats(err) or #jobs == 1 then dl.err = err; dl.stop = true
          else dl.list_err, dl.lists_failed = err, dl.lists_failed + 1 end
          later(1, step)
          return
        end
        for i = 1, math.min(n, #items) do
          local id = tostring(items[i].id)
          if not seen[id] then seen[id] = true; got[#got + 1] = items[i] end
        end
        if #jobs > 1 then dl_view(); E.refresh() end
        later(1, step)
      end)
    end
    step()
  end

  function M.download(kind, id, title, n) M.download_many(title, { { kind = kind, id = id } }, n) end

  function M.download_choice(kind, id, title)
    local function go(n) return function() M.download(kind, id, title, n) end end
    choice = { title = title, lines = { 'Keep for reading without Wi-Fi:' }, btns = {
      { label = 'Download newest 5', fn = go(5) }, { label = 'Download newest 10', fn = go(10) },
      { label = 'Download newest 20', fn = go(20) }, { label = 'Close', fn = M.close } } }
  end

  function M.delete_choice()
    local all, rd = M.count(), M.read_count()
    local function del(read_only, n)
      return function()
        choice = nil
        if n == 0 then E.note(read_only and 'none read to the end' or 'no offline articles'); return end
        E.note(M.delete(read_only) .. ' offline articles deleted')
      end
    end
    choice = { title = 'Offline articles', lines = { all .. ' kept, ' .. rd .. ' read to the end' }, btns = {
      { label = 'Delete read (' .. rd .. ')', again = 'Tap again: delete read (' .. rd .. ')', fn = del(true, rd) },
      { label = 'Delete all (' .. all .. ')', again = 'Tap again: delete all (' .. all .. ')', fn = del(false, all) },
      { label = 'Close', fn = M.close } } }
  end

  local function layout()
    local W, H = E.dims()
    local x, w, y = 16, W - 32, math.max(16, math.floor(H / 8))
    local cy = y + 20 + 44 + #choice.lines * 30 + 10
    local btns = {}
    for i = 1, #choice.btns do btns[i] = { x = x + 16, y = cy, w = w - 32, h = 52 }; cy = cy + 64 end
    return { box = { x = x, y = y, w = w, h = cy - y + 4 }, btns = btns }
  end
  local function inside(r, x, y) return x >= r.x and x < r.x + r.w and y >= r.y and y < r.y + r.h end

  -- the box alone on the screen, like the preview
  function M.draw(gg)
    local F = ctx.fonts
    local L = layout()
    local b = L.box
    gg:rect(b.x, b.y, b.w, b.h)
    gg:rect(b.x + 3, b.y + 3, b.w - 6, b.h - 6)
    gg:text(b.x + 16, b.y + 20, E.fit(choice.title, F and F.large, b.w - 32), { font = F and F.large })
    for i, ln in ipairs(choice.lines) do
      gg:text(b.x + 16, b.y + 64 + (i - 1) * 30, E.fit(ln, F and F.small, b.w - 32), { font = F and F.small })
    end
    for i, r in ipairs(L.btns) do
      local c = choice.btns[i]
      gg:rect(r.x, r.y, r.w, r.h)
      gg:text(r.x + 16, r.y + 14, E.fit(c.armed and c.again or c.label, F and F.medium, r.w - 32), { font = F and F.medium })
    end
  end

  -- a button acts (one with "again" asks for a second tap first); outside the box closes it,
  -- except while a download runs (Stop or Back ends that)
  function M.tap(x, y)
    local L = layout()
    for i, r in ipairs(L.btns) do
      if inside(r, x, y) then
        local c = choice.btns[i]
        if c.again and not c.armed then
          for _, o in ipairs(choice.btns) do o.armed = nil end
          c.armed = true
          return
        end
        c.fn()
        return
      end
    end
    if not inside(L.box, x, y) and not (dl and not dl.done) then M.close() end
  end

  function M.back()
    if dl and not dl.done then dl.stop = true; dl_view() else M.close() end
  end

  return M
end

return O

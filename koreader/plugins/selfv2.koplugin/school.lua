--[[
School: dates, deadlines and notes from the "law school" page in Notion.
- Dates and assignments are read from the tables on "Semester I Notes" (Important dates; Assignments).
- Notes: each subject page is turned into a book (HTML) on the Kindle and opened in KOReader.
  A copy is kept for offline reading and only fetched again when the page changes in Notion.
Installed onto Canvas by main.lua: dofile("school.lua")(Canvas, ctx).
]]

local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local _ = require("gettext")

return function(Canvas, ctx)
local N = ctx.N
local BLACK, WHITE, GREY, LIGHT = ctx.BLACK, ctx.WHITE, ctx.GREY, ctx.LIGHT

local LAW_SCHOOL = "41b26113-480c-8000-be07-cea88a87b85f"
local NOTES_DIR = "/mnt/us/documents/School"
local MONTHS = { jan = 1, feb = 2, mar = 3, apr = 4, may = 5, jun = 6, jul = 7, aug = 8, sep = 9, oct = 10, nov = 11, dec = 12 }

---------------------------------------------------------------- reading the Notion pages

local function cellsOf(row)
    local out = {}
    for i, c in ipairs((row.table_row or {}).cells or {}) do out[i] = N.plain(c):gsub("%s+", " "):match("^%s*(.-)%s*$") end
    return out
end

local function parseDate(s)
    local d, mon, y = (s or ""):match("(%d+)%s+(%a+)%s+(%d%d%d%d)")
    local m = mon and MONTHS[mon:sub(1, 3):lower()]
    if not m then return nil end
    return string.format("%04d-%02d-%02d", tonumber(y), m, tonumber(d))
end

local SHORT = {
    ["law of contract"] = "Contract", ["constitutional law i"] = "Consti I", ["criminal law (bns)"] = "BNS",
    ["jurisprudence"] = "Jurisprudence", ["law of torts & consumer protection"] = "Torts",
    ["professional skills & orientation lectures"] = "Orientation",
}
local function shortName(t)
    local l = (t or ""):lower()
    if SHORT[l] then return SHORT[l] end
    if l:find("class test") then return "Class test" end
    if l:find("assignment") then return "Assignments" end
    if l:find("moot") then return "Moot" end
    return #t > 14 and (t:sub(1, 13) .. "…") or t
end

-- everything the School page shows, read from Notion
local function fetchSchool()
    local ok, top = N.childrenAll(LAW_SCHOOL)
    if not ok then return false, top end
    local data = { dates = {}, assign = {}, notes = {} }
    local semester
    for _i, b in ipairs(top) do
        if b.type == "child_page" then
            local t = b.child_page.title or ""
            if t:lower():find("semester") then semester = b.id
            else table.insert(data.notes, { id = b.id, title = t, short = shortName(t) }) end
        end
    end
    if not semester then return true, data end
    local ok2, blocks = N.childrenAll(semester)
    if not ok2 then return false, blocks end
    local subjects = {}
    for _i, b in ipairs(blocks) do
        if b.type == "child_page" then
            local t = b.child_page.title or ""
            table.insert(subjects, { id = b.id, title = t, short = shortName(t) })
        elseif b.type == "table" then
            local okr, rows = N.childrenAll(b.id)
            if okr and rows[1] then
                local head = cellsOf(rows[1])
                local h1 = (head[1] or ""):lower()
                if h1 == "date" then
                    for r = 2, #rows do
                        local c = cellsOf(rows[r])
                        local iso = parseDate(c[1])
                        if iso then table.insert(data.dates, { date = iso, time = c[2] or "", what = c[3] or "" }) end
                    end
                elseif h1 == "subject" and (head[3] or ""):lower():find("status") then
                    for r = 2, #rows do
                        local c = cellsOf(rows[r])
                        local due = (c[2] or ""):match("[Dd]ue (%d+ %a+)")
                        local topic = (c[2] or ""):gsub("%s*–%s*[Dd]ue %d+ %a+", ""):gsub("%s*%-%s*[Dd]ue %d+ %a+", ""):gsub("^%(No%. %d+%)%s*", "")
                        table.insert(data.assign, { subject = c[1] or "", topic = topic, status = (c[3] or ""):gsub("^[^%w]+%s*", ""), due = due })
                    end
                end
            end
        end
    end
    -- subjects first, then the other pages (moot, etc.)
    for i = #subjects, 1, -1 do table.insert(data.notes, 1, subjects[i]) end
    -- by date, then by start time ("8:00–8:30 am" → 8:00)
    local function startMin(t)
        local h, m = (t or ""):match("(%d+):(%d+)")
        if not h then return 0 end
        h, m = tonumber(h), tonumber(m)
        local ap = (t or ""):lower():match("([ap])m")
        local first = (t or ""):match("^[^–-]*") or ""
        local ap1 = first:lower():match("([ap])m") or ap
        if ap1 == "p" and h < 12 then h = h + 12 end
        return h * 60 + m
    end
    table.sort(data.dates, function(a, b)
        if a.date ~= b.date then return a.date < b.date end
        return startMin(a.time) < startMin(b.time)
    end)
    return true, data
end

---------------------------------------------------------------- notes → a book for KOReader

local function esc(s) return (s or ""):gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;") end

local function rich(rt)
    local out = {}
    for _i, r in ipairs(type(rt) == "table" and rt or {}) do
        local t = esc(r.plain_text or "")
        local a = r.annotations or {}
        if a.code then t = "<code>" .. t .. "</code>" end
        if a.bold then t = "<b>" .. t .. "</b>" end
        if a.italic then t = "<i>" .. t .. "</i>" end
        if a.strikethrough then t = "<s>" .. t .. "</s>" end
        out[#out + 1] = t
    end
    return (table.concat(out):gsub("\n", "<br/>"))
end

local function render(blocks, depth, out)
    local list
    local function closeList() if list then out[#out + 1] = "</" .. list .. ">"; list = nil end end
    for _i, b in ipairs(blocks) do
        local t = b.type
        local v = b[t] or {}
        local kids = ""
        if b.has_children and depth < 4 and t ~= "child_page" and t ~= "child_database" then
            local ok, ch = N.childrenAll(b.id)
            if ok then
                if t == "table" then
                    local rows = {}
                    for r, row in ipairs(ch) do
                        local cells = {}
                        for _j, c in ipairs((row.table_row or {}).cells or {}) do
                            local tag = (r == 1 and v.has_column_header) and "th" or "td"
                            cells[#cells + 1] = "<" .. tag .. ">" .. rich(c) .. "</" .. tag .. ">"
                        end
                        rows[#rows + 1] = "<tr>" .. table.concat(cells) .. "</tr>"
                    end
                    kids = table.concat(rows)
                else
                    local sub = {}
                    render(ch, depth + 1, sub)
                    kids = table.concat(sub)
                end
            end
        end
        if t == "bulleted_list_item" or t == "numbered_list_item" or t == "to_do" then
            local want = (t == "numbered_list_item") and "ol" or "ul"
            if list ~= want then closeList(); out[#out + 1] = "<" .. want .. ">"; list = want end
            local box = (t == "to_do") and (v.checked and "☑ " or "☐ ") or ""
            out[#out + 1] = "<li>" .. box .. rich(v.rich_text) .. kids .. "</li>"
        else
            closeList()
            if t == "heading_1" then out[#out + 1] = "<h1>" .. rich(v.rich_text) .. "</h1>" .. kids
            elseif t == "heading_2" then out[#out + 1] = "<h2>" .. rich(v.rich_text) .. "</h2>" .. kids
            elseif t == "heading_3" then out[#out + 1] = "<h3>" .. rich(v.rich_text) .. "</h3>" .. kids
            elseif t == "paragraph" then
                local p = rich(v.rich_text)
                if p ~= "" then out[#out + 1] = "<p>" .. p .. "</p>" end
                out[#out + 1] = kids
            elseif t == "quote" then out[#out + 1] = "<blockquote>" .. rich(v.rich_text) .. kids .. "</blockquote>"
            elseif t == "callout" then
                local icon = (v.icon and v.icon.emoji) and (v.icon.emoji .. " ") or ""
                out[#out + 1] = "<div class='callout'>" .. esc(icon) .. rich(v.rich_text) .. kids .. "</div>"
            elseif t == "toggle" then out[#out + 1] = "<p><b>" .. rich(v.rich_text) .. "</b></p><div class='toggle'>" .. kids .. "</div>"
            elseif t == "code" then out[#out + 1] = "<pre>" .. rich(v.rich_text) .. "</pre>"
            elseif t == "divider" then out[#out + 1] = "<hr/>"
            elseif t == "table" then out[#out + 1] = "<table>" .. kids .. "</table>"
            elseif t == "child_page" then out[#out + 1] = "<p><i>→ " .. esc(v.title) .. " (open it from School)</i></p>"
            else out[#out + 1] = kids end
        end
    end
    closeList()
end

local CSS = [[
body{font-family:serif;line-height:1.45;margin:0 3%}
h1{font-size:1.5em}h2{font-size:1.25em;margin-top:1.2em}h3{font-size:1.1em}
table{border-collapse:collapse;width:100%;margin:.6em 0;font-size:.9em}
td,th{border:1px solid #666;padding:3px 5px;vertical-align:top}th{background:#ddd}
.callout{border:1px solid #888;padding:.4em .6em;margin:.6em 0}
.toggle{margin-left:1em}blockquote{border-left:3px solid #888;margin:.6em 0;padding-left:.6em}
li{margin:.15em 0}code,pre{font-family:monospace}
]]

-- write a Notion page as an HTML book; returns its path
local function exportPage(note, edited)
    local ok, blocks = N.childrenAll(note.id)
    if not ok then return false, blocks end
    local out = {}
    render(blocks, 1, out)
    if lfs.attributes(NOTES_DIR, "mode") ~= "directory" then lfs.mkdir(NOTES_DIR) end
    local path = NOTES_DIR .. "/" .. (note.title:gsub("[/\\:*?\"<>|]", "-")) .. ".html"
    local fh = io.open(path, "w")
    if not fh then return false, "can't write" end
    fh:write("<!DOCTYPE html><html><head><meta charset='utf-8'/><title>", esc(note.title), "</title><style>", CSS,
        "</style></head><body><h1>", esc(note.title), "</h1>", table.concat(out), "</body></html>")
    fh:close()
    local seen = G_reader_settings:readSetting("selfv2_school_notes") or {}
    seen[note.id] = edited
    G_reader_settings:saveSetting("selfv2_school_notes", seen)
    return true, path
end

---------------------------------------------------------------- the page

function Canvas:schoolFresh() return self.schoold ~= nil end

function Canvas:loadSchool()
    if not self.schoold then
        -- show the last copy right away while fetching
        local cached = G_reader_settings:readSetting("selfv2_school_cache")
        if cached then self.schoold = cached; self.schoold.stale = true end
    end
    if not N.token() then self.plugin:notionSetup(false) return end
    ctx.online(function()
        local ok, data = fetchSchool()
        if not ok then
            if tostring(data):find("404") or tostring(data):lower():find("could not find") then
                UIManager:show(InfoMessage:new{ text = _("Notion couldn't find your \"law school\" page. In Notion, open it → ••• → Connections and add your self.v2 integration.") })
            else
                self:notionError(data)
            end
            return
        end
        self.schoold = data
        G_reader_settings:saveSetting("selfv2_school_cache", data)
        self:rebuild("full")
    end)
end

local function dayLabel(iso)
    return (os.date("%a %d %b", N.dateTime(iso)):gsub(" 0", " "))
end

local function daysUntil(iso)
    local a, b = N.dateTime(N.today()), N.dateTime(iso)
    return math.floor((b - a) / 86400 + 0.5)
end

function Canvas:buildSchool()
    local L = self.L.school
    self:homePill(L.back)
    self:refreshPill(L.refresh[1], L.refresh[2], L.refresh[3], L.refresh[4])
    local d = self.schoold
    if not d then
        self:lines("Loading from Notion…", "sans", 17, 52, L.next[2] + 50, 600, 1, GREY)
        return
    end
    local today = N.today()
    local upcoming = {}
    for _i, e in ipairs(d.dates or {}) do if e.date >= today then table.insert(upcoming, e) end end

    -- coming up (on the cow print)
    local X = L.next
    local fg = self.texfg
    local nx = upcoming[1]
    if nx then
        local n = daysUntil(nx.date)
        local when = n == 0 and "Today" or (n == 1 and "Tomorrow" or ("in " .. n .. " days"))
        self:text("COMING UP", "sans", 12, X[1] + 22, X[2] + 16, fg, true)
        self:lines(nx.what, "serif", 26, X[1] + 22, X[2] + 38, X[3] - 44, 1, fg)
        self:text(dayLabel(nx.date) .. (nx.time ~= "" and (" · " .. nx.time) or ""), "sans", 16, X[1] + 22, X[2] + 84, fg, true)
        local w = self:measure(when, "sans", 15, true) + 34
        self:pill(when, X[1] + X[3] - 22 - w, X[2] + 78, 34, "light", 15, w)
        G_reader_settings:saveSetting("selfv2_school_next", { date = nx.date, what = nx.what })
    else
        self:text("COMING UP", "sans", 12, X[1] + 22, X[2] + 16, fg, true)
        self:lines("Nothing on the calendar. Add dates to the table on Semester I Notes.", "sans", 17, X[1] + 22, X[2] + 50, X[3] - 44, 2, fg, 24)
    end

    -- dates
    local D = L.dates
    self:text("Dates", "serif", 22, D[1] + 22, D[2] + 16)
    if d.stale then self:rtext("Offline copy", "sans", 13, D[1] + D[3] - 22, D[2] + 22, GREY, true)
    else self:rtext("From Semester I Notes", "sans", 13, D[1] + D[3] - 22, D[2] + 22, GREY) end
    if #upcoming == 0 then self:lines("No upcoming dates.", "sans", 16, D[1] + 22, D[2] + 64, 600, 1, GREY) end
    local rows = 7
    for i, e in ipairs(upcoming) do
        if i > rows then
            self:rtext("+ " .. (#upcoming - rows) .. " more", "sans", 13, D[1] + D[3] - 22, D[2] + D[4] - 26, GREY, true)
            break
        end
        local y = D[2] + 56 + (i - 1) * 32
        local isToday = e.date == today
        if isToday then self:box(D[1] + 12, y - 4, D[3] - 24, 30, LIGHT, 10) end
        self:text(dayLabel(e.date), "sans", 15, D[1] + 22, y, BLACK, true)
        self:lines(e.time, "sans", 13, D[1] + 140, y + 2, 120, 1, GREY)
        self:lines(e.what, "sans", 15, D[1] + 266, y, D[3] - 288, 1, BLACK)
    end

    -- assignments
    local A = L.assign
    self:text("Assignments", "serif", 22, A[1] + 22, A[2] + 16)
    self:rtext("Handwritten · scan & email", "sans", 13, A[1] + A[3] - 22, A[2] + 22, GREY)
    for i, a in ipairs(d.assign or {}) do
        if i > 5 then break end
        local y = A[2] + 54 + (i - 1) * 28
        local subj = a.subject:lower()
        local short = subj:find("tort") and "Torts" or subj:find("juris") and "Jurisprudence" or subj:find("bns") and "BNS"
            or subj:find("consti") and "Consti I" or subj:find("contract") and "Contract" or a.subject
        self:lines(short, "sans", 14, A[1] + 22, y, 140, 1, BLACK, nil, true)
        self:lines(a.topic .. (a.due and ("  · due " .. a.due) or ""), "sans", 14, A[1] + 170, y, 380, 1, a.due and BLACK or GREY)
        local st = a.status ~= "" and a.status or "—"
        local pending = st:lower():find("pending") or st:lower():find("await")
        local w = self:measure(st, "sans", 12, true) + 24
        self:pill(st, A[1] + A[3] - 22 - w, y - 3, 24, pending and "dark" or "grey", 12, w)
    end

    -- notes: open a subject as a book
    local Nt = L.notes
    self:text("Notes", "serif", 22, Nt[1] + 22, Nt[2] + 16)
    self:rtext("Opens as a book · kept for offline", "sans", 13, Nt[1] + Nt[3] - 22, Nt[2] + 22, GREY)
    local cols, gap = 3, 10
    local bw = (Nt[3] - 44 - gap * (cols - 1)) / cols
    for i, note in ipairs(d.notes or {}) do
        if i > 9 then break end
        local x = Nt[1] + 22 + ((i - 1) % cols) * (bw + gap)
        local y = Nt[2] + 56 + math.floor((i - 1) / cols) * 42
        self:pill(note.short, x, y, 36, "outline", 15, bw)
        self:zone({ x, y - 3, bw, 42 }, function() self:openNotes(note) end)
    end
end

-- open a subject's notes: fetch only if the page changed in Notion since the copy on the Kindle
function Canvas:openNotes(note)
    local path = NOTES_DIR .. "/" .. (note.title:gsub("[/\\:*?\"<>|]", "-")) .. ".html"
    local have = lfs.attributes(path, "mode") == "file"
    local function open(p)
        self:close()
        ctx.openBook(p)
    end
    local NetworkMgr = require("ui/network/manager")
    local online = true
    if NetworkMgr.isOnline then online = NetworkMgr:isOnline() elseif NetworkMgr.isConnected then online = NetworkMgr:isConnected() end
    if not online then
        if have then open(path) else
            UIManager:show(InfoMessage:new{ text = _("These notes aren't on the Kindle yet. Connect to Wi-Fi and tap again."), timeout = 3 })
        end
        return
    end
    ctx.online(function()
        local ok, pg = N.page(note.id)
        local edited = ok and pg.last_edited_time or nil
        local seen = G_reader_settings:readSetting("selfv2_school_notes") or {}
        if have and edited and seen[note.id] == edited then open(path) return end
        local msg = InfoMessage:new{ text = string.format(_("Getting %s from Notion…\nLong pages take a minute the first time."), note.title) }
        UIManager:show(msg)
        UIManager:forceRePaint()
        local ok2, res = exportPage(note, edited)
        UIManager:close(msg)
        if ok2 then open(res)
        elseif have then open(path)
        else self:notionError(res) end
    end)
end

end

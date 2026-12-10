-- Fussball-Liga (Skript-Variante der eingebauten App "fussball"), Skript-API Level 13.
-- Zwei Seiten (Team, Liga-Tabelle) in drei Stilen (Bento/Slate/Nano) und das Dashboard-Widget "Naechstes Spiel".
-- Datenquellen:
--   OpenLigaDB (api.openligadb.de, ohne Schluessel): Bundesliga, 2. Bundesliga, 3. Liga (Tabelle + Spiele des Vereins)
--   und DFB-Pokal (alle Pokalspiele der Saison, kein Tabellenblatt).
--   football-data.org (v4, Schluessel im Header X-Auth-Token, apiLevel 13): Premier League, La Liga, Serie A, Ligue 1,
--   Eredivisie, Primeira Liga, Championship, Serie A Brasilien.
-- Ablauf: on_fetch holt Tabelle und Spiele, ordnet jedem Verein Wappenkuerzel und -farbe zu (assets/crests.txt) und legt
-- alles als kleine Textdatei "d" ab (Kopfzeile H mit Auswahl-Signatur, dann T Tabelle, L letzte, N kommende Spiele, W naechstes
-- Spiel ueber alle Wettbewerbe fuers Widget). Fehler stehen in der Datei "e". on_draw/on_widget lesen nur diese Dateien.
-- Die Signatur (Liga|Verein) verhindert, dass nach einem Wechsel der Auswahl noch Daten der alten Auswahl erscheinen.
-- Der Vereinsname im Einstellungsfeld "team" darf eine Vereinsnummer (OpenLigaDB bzw. football-data.org) oder ein Name sein.
-- Echte Wappen: Wikimedia-Adresse des Anbieters, PNG von football-data.org oder Wikipedia (de/en); die gefundene Adresse wird
-- je Verein in der Datei "cu" gemerkt (danach 1 Abruf). Sonst und als Rueckfall das Kuerzel-Wappen in der Vereinsfarbe.

local EN = false
local function T(de, en) if EN then return en end return de end
local SHOW = true -- Zusatzinfos (Heim/Auswärts, Spielort im nächsten Spiel): Einstellung "details"; in der Vorschau (ctx.preview) immer

--#include text
--#include dates
--#include ui
--#include theme

local OLDB = "https://api.openligadb.de/"
local FDB = "https://api.football-data.org/v4/"
local LIVE_SEC = 130 * 60 -- laenger als 90 Min. + Pause + Nachspielzeit gilt ein offenes Spiel nicht mehr als live
local LIVE_NOW = false -- gesetzt von saveData: das Spiel im Dashboard-Widget laeuft gerade

-- Live-Takt (apiLevel 32, system.live): laeuft das Spiel des Widgets, meldet die App der Firmware den gewuenschten Dashboard-Takt
-- (Einstellungen "Live-Aktualisierung"). Die Firmware wendet ihn nur an, wenn das Widget im Dashboard liegt; bei schwachem Akku
-- (Stufe >= 1) wird nichts gemeldet. Aeltere Firmware ohne system.live: stillschweigend nichts.
local function liveTick(ctx, live)
  if type(system) ~= "table" or type(system.live) ~= "function" then return end
  local mins = 0
  if live and ctx.cfg.liveRefresh ~= false then
    mins = tonumber(ctx.cfg.liveRefreshMin) or 10
    local s = type(system.settings) == "function" and system.settings() or nil
    if type(s) == "table" and (s.stage or 0) >= 1 then mins = 0 end
  end
  system.live(mins)
end

local CL = { "Champions League", "Champions League" }
local EU = { "Europa-Plätze", "Europe spots" }
local UP = { "Aufstieg", "Promotion" }
local RELE = { "Relegation", "Relegation" }
-- n Name, o OpenLigaDB-Kuerzel, c Wettbewerb ist ein Pokal (keine Tabelle), z {Zone 1, Zone 2, Abstieg}, l1/l2 Zonen-Texte
local LEAGUES = {
  BL1 = { n = "Bundesliga", o = "bl1", z = { 4, 2, 3 }, l1 = CL, l2 = EU },
  BL2 = { n = "2. Bundesliga", o = "bl2", z = { 2, 1, 2 }, l1 = UP, l2 = RELE },
  BL3 = { n = "3. Liga", o = "bl3", z = { 2, 1, 4 }, l1 = UP, l2 = RELE },
  DFB = { n = "DFB-Pokal", o = "dfb", c = true, z = { 0, 0, 0 } },
  PL = { n = "Premier League", z = { 4, 2, 3 }, l1 = CL, l2 = EU },
  PD = { n = "La Liga", z = { 4, 2, 3 }, l1 = CL, l2 = EU },
  SA = { n = "Serie A", z = { 4, 2, 3 }, l1 = CL, l2 = EU },
  FL1 = { n = "Ligue 1", z = { 3, 2, 3 }, l1 = CL, l2 = EU },
  DED = { n = "Eredivisie", z = { 2, 2, 2 }, l1 = CL, l2 = EU },
  PPL = { n = "Primeira Liga", z = { 2, 2, 2 }, l1 = CL, l2 = EU },
  ELC = { n = "Championship", z = { 2, 4, 3 }, l1 = UP, l2 = { "Playoffs", "Playoffs" } },
  BSA = { n = "Série A (Brasilien)", z = { 4, 2, 4 }, l1 = { "Libertadores", "Libertadores" }, l2 = { "Sudamericana", "Sudamericana" } },
}

local COLS = { r = color.RED, b = color.BLUE, g = color.GREEN, y = color.YELLOW, k = color.BLACK }

-- ---------------------------------------------------------------------------
-- Helfer
-- ---------------------------------------------------------------------------

local FOLD = { -- Latin-1 + Latin Erweitert-A (U+00C0-U+017F) auf ASCII gefaltet: franzoesisch, spanisch, nordisch, osteuropaeisch ...
  ["\195\128"]="a", ["\195\129"]="a", ["\195\130"]="a", ["\195\131"]="a", ["\195\132"]="a", ["\195\133"]="a", ["\195\134"]="ae",
  ["\195\135"]="c", ["\195\136"]="e", ["\195\137"]="e", ["\195\138"]="e", ["\195\139"]="e", ["\195\140"]="i", ["\195\141"]="i",
  ["\195\142"]="i", ["\195\143"]="i", ["\195\144"]="d", ["\195\145"]="n", ["\195\146"]="o", ["\195\147"]="o", ["\195\148"]="o",
  ["\195\149"]="o", ["\195\150"]="o", ["\195\151"]="", ["\195\152"]="o", ["\195\153"]="u", ["\195\154"]="u", ["\195\155"]="u",
  ["\195\156"]="u", ["\195\157"]="y", ["\195\158"]="th", ["\195\159"]="ss", ["\195\160"]="a", ["\195\161"]="a", ["\195\162"]="a",
  ["\195\163"]="a", ["\195\164"]="a", ["\195\165"]="a", ["\195\166"]="ae", ["\195\167"]="c", ["\195\168"]="e", ["\195\169"]="e",
  ["\195\170"]="e", ["\195\171"]="e", ["\195\172"]="i", ["\195\173"]="i", ["\195\174"]="i", ["\195\175"]="i", ["\195\176"]="d",
  ["\195\177"]="n", ["\195\178"]="o", ["\195\179"]="o", ["\195\180"]="o", ["\195\181"]="o", ["\195\182"]="o", ["\195\183"]="",
  ["\195\184"]="o", ["\195\185"]="u", ["\195\186"]="u", ["\195\187"]="u", ["\195\188"]="u", ["\195\189"]="y", ["\195\190"]="th",
  ["\195\191"]="y", ["\196\128"]="a", ["\196\129"]="a", ["\196\130"]="a", ["\196\131"]="a", ["\196\132"]="a", ["\196\133"]="a",
  ["\196\134"]="c", ["\196\135"]="c", ["\196\136"]="c", ["\196\137"]="c", ["\196\138"]="c", ["\196\139"]="c", ["\196\140"]="c",
  ["\196\141"]="c", ["\196\142"]="d", ["\196\143"]="d", ["\196\144"]="d", ["\196\145"]="d", ["\196\146"]="e", ["\196\147"]="e",
  ["\196\148"]="e", ["\196\149"]="e", ["\196\150"]="e", ["\196\151"]="e", ["\196\152"]="e", ["\196\153"]="e", ["\196\154"]="e",
  ["\196\155"]="e", ["\196\156"]="g", ["\196\157"]="g", ["\196\158"]="g", ["\196\159"]="g", ["\196\160"]="g", ["\196\161"]="g",
  ["\196\162"]="g", ["\196\163"]="g", ["\196\164"]="h", ["\196\165"]="h", ["\196\166"]="h", ["\196\167"]="h", ["\196\168"]="i",
  ["\196\169"]="i", ["\196\170"]="i", ["\196\171"]="i", ["\196\172"]="i", ["\196\173"]="i", ["\196\174"]="i", ["\196\175"]="i",
  ["\196\176"]="i", ["\196\177"]="i", ["\196\178"]="ij", ["\196\179"]="ij", ["\196\180"]="j", ["\196\181"]="j", ["\196\182"]="k",
  ["\196\183"]="k", ["\196\184"]="k", ["\196\185"]="l", ["\196\186"]="l", ["\196\187"]="l", ["\196\188"]="l", ["\196\189"]="l",
  ["\196\190"]="l", ["\196\191"]="l", ["\197\128"]="l", ["\197\129"]="l", ["\197\130"]="l", ["\197\131"]="n", ["\197\132"]="n",
  ["\197\133"]="n", ["\197\134"]="n", ["\197\135"]="n", ["\197\136"]="n", ["\197\137"]="n", ["\197\138"]="n", ["\197\139"]="n",
  ["\197\140"]="o", ["\197\141"]="o", ["\197\142"]="o", ["\197\143"]="o", ["\197\144"]="o", ["\197\145"]="o", ["\197\146"]="oe",
  ["\197\147"]="oe", ["\197\148"]="r", ["\197\149"]="r", ["\197\150"]="r", ["\197\151"]="r", ["\197\152"]="r", ["\197\153"]="r",
  ["\197\154"]="s", ["\197\155"]="s", ["\197\156"]="s", ["\197\157"]="s", ["\197\158"]="s", ["\197\159"]="s", ["\197\160"]="s",
  ["\197\161"]="s", ["\197\162"]="t", ["\197\163"]="t", ["\197\164"]="t", ["\197\165"]="t", ["\197\166"]="t", ["\197\167"]="t",
  ["\197\168"]="u", ["\197\169"]="u", ["\197\170"]="u", ["\197\171"]="u", ["\197\172"]="u", ["\197\173"]="u", ["\197\174"]="u",
  ["\197\175"]="u", ["\197\176"]="u", ["\197\177"]="u", ["\197\178"]="u", ["\197\179"]="u", ["\197\180"]="w", ["\197\181"]="w",
  ["\197\182"]="y", ["\197\183"]="y", ["\197\184"]="y", ["\197\185"]="z", ["\197\186"]="z", ["\197\187"]="z", ["\197\188"]="z",
  ["\197\189"]="z", ["\197\190"]="z", ["\197\191"]="s",
}

-- Vergleichsschluessel eines Vereinsnamens: klein, Umlaute gefaltet, nur a-z0-9 ("1. FC Köln" == "1.FC Koeln" -> "1fckoln")
local function nk(s)
  s = tostring(s or ""):lower():gsub("[\195-\197][\128-\191]", FOLD)
  return (s:gsub("[^%w]", ""))
end

-- Name, unter dem ein Wappen geladen wurde (voller Vereinsname, sonst Kurzname) - wie loadCrest
local function cname(full, short) return (full ~= nil and full ~= "") and full or short end


local function splitTabs(line)
  local out = {}
  for f in (line .. "\t"):gmatch("([^\t]*)\t") do out[#out + 1] = f end
  return out
end

-- Alle Objekte der obersten Ebene einer JSON-Liste einzeln lesen (json.decode nimmt nur 24 KB; die Liste darf groesser sein).
local function eachObj(body, f)
  for obj in body:gmatch("%b{}") do
    local t = json.decode(obj)
    if type(t) == "table" then f(t) end
  end
end

local function n0(v) return tonumber(v) or 0 end

-- Zeitzone: Abstand der Ortszeit zu UTC aus time.localtime() und der EU-Sommerzeitregel (wie das Formel-1-Paket)
local function euDst(e)
  local y = cfd(e // 86400)
  local function lastSunday(m)
    local d31 = dfc(y, m, 31)
    return d31 - ((d31 + 4) % 7)
  end
  return e >= lastSunday(3) * 86400 + 3600 and e < lastSunday(10) * 86400 + 3600
end

local OFF_NOW = nil
local function offsetNow()
  if OFF_NOW ~= nil then return OFF_NOW end
  local lt, now = time.localtime(), time.now()
  if lt == nil or now == nil then OFF_NOW = false; return false end
  local ls = dfc(lt.year, lt.month, lt.day) * 86400 + lt.hour * 3600 + lt.min * 60 + lt.sec
  local off = math.floor((ls - now) / 900 + 0.5) * 900
  if off < -14 * 3600 or off > 14 * 3600 then off = 0 end
  OFF_NOW = off
  return off
end

local function offsetAt(e)
  local off = offsetNow()
  if off == false then return 0 end
  local std = off - (euDst(time.now()) and 3600 or 0)
  if std == 0 or std == 3600 or std == 7200 then return std + (euDst(e) and 3600 or 0) end
  return off
end

local WD_DE = { "So", "Mo", "Di", "Mi", "Do", "Fr", "Sa" }
local WD_EN = { "Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat" }

local function localParts(e)
  local le = e + offsetAt(e)
  local days = le // 86400
  local sod = le - days * 86400
  local y, m, d = cfd(days)
  return { year = y, month = m, day = d, hour = sod // 3600, min = (sod % 3600) // 60, wday = (days + 4) % 7 }
end

-- "Sa 22.08."
local function fmtDate(e)
  local p = localParts(e)
  return string.format("%s %02d.%02d.", (EN and WD_EN or WD_DE)[p.wday + 1], p.day, p.month)
end

-- "Sa 22.08. · 15:30"
local function fmtDateTime(e)
  local p = localParts(e)
  return fmtDate(e) .. string.format(" · %02d:%02d", p.hour, p.min)
end

-- Anstosszeit (UTC) eines OpenLigaDB-Spiels: bevorzugt matchDateTimeUTC, sonst matchDateTime (Ortszeit Deutschland)
local function whenOf(m)
  local e = parseIso(m.matchDateTimeUTC)
  if e then return e end
  e = parseIso(m.matchDateTime)
  if e then return e - (euDst(e) and 7200 or 3600) end
  return nil
end

-- ---------------------------------------------------------------------------
-- Wappen: Kuerzel + Farbe (assets/crests.txt), Rueckfall wie die eingebaute App
-- ---------------------------------------------------------------------------

local ASSET = nil

local function deriveTla(name)
  local t, n = {}, 0
  for w in name:gmatch("[^%s%.%-]+") do
    n = n + 1
    if n <= 3 then t[#t + 1] = w:sub(1, 1):upper() end
  end
  if n == 1 then return nk(name):sub(1, 3):upper() end
  local s = table.concat(t)
  return s ~= "" and s or "?"
end

local function hashColor(tla)
  local sum = 0
  for i = 1, #tla do sum = sum + tla:byte(i) end
  return ({ "b", "g", "r", "k" })[sum % 4 + 1]
end

-- Gibt Kuerzel und Farbbuchstabe zurueck. apiTla: Kuerzel der API (football-data.org), sonst wird es aus dem Namen gesucht/abgeleitet.
local function crestOf(code, name, full, apiTla)
  if ASSET == nil then ASSET = asset.read("crests") or "" end
  local tla, col
  if apiTla and apiTla ~= "" then
    tla = apiTla
    col = ASSET:match("\nt|" .. code .. "|" .. tla:gsub("%W", "%%%0") .. "|(%a)")
  else
    for _, k in ipairs({ nk(name), nk(full) }) do
      if k ~= "" then
        local _, e = ASSET:find("\nn|[^\n]-," .. k .. ",")
        if e then
          tla, col = ASSET:match("^[^|\n]*|(%w+)|(%a)", e + 1)
          if tla then break end
        end
      end
    end
    if not tla then tla = deriveTla(name ~= "" and name or full) end
  end
  return tla, col or hashColor(tla)
end

-- Wappen-Adresse -> PNG-Adresse (SVG-Wappen von Wikimedia liefern ein PNG-Vorschaubild); nil = nicht ladbar
local function crestUrl(url, px)
  if type(url) ~= "string" or not url:find("^https://upload%.wikimedia%.org/") then return nil end
  if url:find("%.svg$") then
    local base, rest = url:match("^(https://upload%.wikimedia%.org/wikipedia/%a+)/(%w/%w%w/[^/]+)$")
    if not base then return nil end
    return base .. "/thumb/" .. rest .. "/" .. px .. "px-" .. rest:match("[^/]+$") .. ".png"
  end
  if url:find("%.png$") or url:find("%.jpe?g$") then return url end
  return nil
end

-- ---------------------------------------------------------------------------
-- Daten lesen (Datei "d") fuer on_draw/on_widget
-- ---------------------------------------------------------------------------

local function cfgOf(ctx)
  local cfg = ctx.cfg
  local code = LEAGUES[cfg.league] and cfg.league or "BL1"
  local team = clean(cfg.team or "", 60)
  return code, LEAGUES[code], team, code .. "|" .. team
end

local function mrec(f)
  return { when = n0(f[2]), home = f[3] == "1", opp = f[4] or "", tla = f[5] or "", col = COLS[f[6]] or color.BLUE,
    gf = n0(f[7]), ga = n0(f[8]), res = f[9] or "", live = f[10] == "1", oppFull = f[11] or "", oppIcon = f[12] or "",
    cn = f[13] or "", cs = f[14] or "", cp = n0(f[15]), cpt = n0(f[16]), inLg = f[17] ~= "0" }
end

local D = nil -- Daten der aktuellen Auswahl, false = keine

local function readData(ctx)
  if D ~= nil then return D end
  D = false
  local _, _, _, sig = cfgOf(ctx)
  local text = file.read("d")
  if not text then return D end
  local d = { tab = {}, last = {}, nxt = {} }
  for line in text:gmatch("[^\n]+") do
    local f = splitTabs(line)
    local k = f[1]
    if k == "H" then
      if f[2] ~= sig then return D end
      d.at = n0(f[3])
      d.own = { id = n0(f[4]), name = f[5] or "", tla = f[6] or "", col = COLS[f[7]] or color.BLUE, venue = f[8] or "",
        pos = n0(f[9]), pts = n0(f[10]), full = f[11] or "", icon = f[12] or "" }
    elseif k == "T" then
      d.tab[#d.tab + 1] = { id = n0(f[2]), pos = #d.tab + 1, name = f[3] or "", tla = f[4] or "", col = COLS[f[5]] or color.BLUE,
        pl = n0(f[6]), w = n0(f[7]), d = n0(f[8]), l = n0(f[9]), gf = n0(f[10]), ga = n0(f[11]), pts = n0(f[12]) }
    elseif k == "L" then d.last[#d.last + 1] = mrec(f)
    elseif k == "N" then d.nxt[#d.nxt + 1] = mrec(f)
    elseif k == "W" then d.wnext = mrec(f)
    end
  end
  if d.own then D = d end
  return D
end

-- ---------------------------------------------------------------------------
-- Abruf
-- ---------------------------------------------------------------------------

local NET = 0
local HTTPN = 0 -- tatsaechliche Anfragen dieses Abrufs (inkl. Wiederholung), Obergrenze der Firmware: 6

local function sleepGap()
  NET = NET + 1
  if NET > 1 then time.sleep(250) end
end

local KEEP_T = { "teamInfoId", "teamName", "shortName", "teamIconUrl", "matches", "won", "draw", "lost", "points", "goals", "opponentGoals" }
local KEEP_M = { "matchDateTimeUTC", "matchDateTime", "matchIsFinished", "leagueShortcut", "teamId", "teamName", "shortName", "teamIconUrl",
  "resultTypeID", "pointsTeam1", "pointsTeam2", "locationStadium", "leagueName", "leagueSeason", "groupName" }
local SKIP_M = { "goals" }
local KEEP_FS = { "type", "position", "id", "name", "shortName", "tla", "crest", "playedGames", "won", "draw", "lost", "points", "goalsFor", "goalsAgainst" }
local SKIP_FS = { "area", "competition", "season", "filters" }
local KEEP_FM = { "utcDate", "status", "code", "id", "name", "shortName", "tla", "crest", "winner", "home", "away", "stage", "matchday" }
local SKIP_FM = { "area", "season", "referees", "odds", "halfTime", "regularTime", "extraTime", "penalties", "filters", "resultSet" }

-- Antwort holen; keep/skip verschlanken die JSON-Antwort schon beim Empfang. Gibt Text oder nil, Fehlercode zurueck.
local function oGet(path, maxBytes, keep, skip)
  sleepGap()
  HTTPN = HTTPN + 1
  local r, err = http.request{ url = OLDB .. path, keep = keep, skip = skip, maxBytes = maxBytes }
  if r == nil and HTTPN < 6 then -- OpenLigaDB antwortet manchmal nicht (Timeout): einmal erneut versuchen
    log("Fussball: " .. tostring(err) .. " - neuer Versuch")
    time.sleep(1500)
    HTTPN = HTTPN + 1
    r, err = http.request{ url = OLDB .. path, keep = keep, skip = skip, maxBytes = maxBytes }
  end
  if r == nil then log("Fussball: " .. tostring(err)); return nil, "net" end
  if r.status ~= 200 then log("Fussball: HTTP " .. tostring(r.status)); return nil, "net" end
  return r.body
end

local function fdGet(path, key, maxBytes, keep, skip)
  sleepGap()
  HTTPN = HTTPN + 1
  local r, err = http.request{ url = FDB .. path, headers = { ["X-Auth-Token"] = key }, keep = keep, skip = skip, maxBytes = maxBytes }
  if r == nil then
    log("Fussball: " .. tostring(err))
    return nil, "net"
  end
  if r.status == 401 or r.status == 403 then return nil, "key" end
  if r.status == 429 then return nil, "rate" end
  if r.status ~= 200 then log("Fussball: HTTP " .. tostring(r.status)); return nil, "net" end
  return r.body
end

local function seasonOf(now)
  local y, m = cfd(now // 86400)
  return m >= 7 and y or y - 1
end

local function isoDay(e)
  local y, m, d = cfd(e // 86400)
  return string.format("%04d-%02d-%02d", y, m, d)
end

-- Tore eines OpenLigaDB-Spiels: Endstand (beendet: nach Verlaengerung vor Endergebnis vor Halbzeit) bzw. Zwischenstand
-- (laufend: letzter Eintrag ohne Elfmeterschiessen); dazu das Elfmeterschiessen, falls vorhanden. Team1 = Heim.
local function oScore(m, fin)
  local fin2, ext, other, half, last, pen
  for _, r in ipairs(type(m.matchResults) == "table" and m.matchResults or {}) do
    if type(r) == "table" then
      local t, a, b = n0(r.resultTypeID), n0(r.pointsTeam1), n0(r.pointsTeam2)
      if t == 5 then
        pen = { a, b }
      else
        last = { a, b }
        if t == 3 then ext = { a, b } elseif t == 2 then fin2 = { a, b } elseif t == 1 then half = { a, b } else other = other or { a, b } end
      end
    end
  end
  if fin then
    local s = ext or fin2 or other or half or { 0, 0 }
    return s[1], s[2], pen and pen[1], pen and pen[2]
  end
  local s = last or { 0, 0 }
  return s[1], s[2]
end

local function resultOf(home, a, b, s1, s2)
  if a == b and s1 and s2 and s1 ~= s2 then a, b = s1, s2 end -- Elfmeterschiessen entscheidet bei Gleichstand
  local own, opp = a, b
  if not home then own, opp = b, a end
  if own > opp then return "W" elseif own < opp then return "L" end
  return "D"
end

local function tName(t)
  local n = clean(t.shortName or "", 25)
  if n == "" then n = clean(t.teamName or "", 25) end
  return n
end

-- Spiel eines Vereins aus einem OpenLigaDB-Spieleintrag; nil, wenn der Verein nicht beteiligt ist.
local function oMatch(code, m, id, now)
  local t1, t2 = m.team1, m.team2
  if type(t1) ~= "table" or type(t2) ~= "table" then return nil end
  local home
  if n0(t1.teamId) == id then home = true elseif n0(t2.teamId) == id then home = false else return nil end
  local when = whenOf(m)
  if not when then return nil end
  local opp, own = home and t2 or t1, home and t1 or t2
  local fin = m.matchIsFinished == true
  local g1, g2, s1, s2 = oScore(m, fin)
  local live = (not fin) and when <= now and now - when < LIVE_SEC
  local oppName = tName(opp)
  local tla, col = crestOf(code, oppName, opp.teamName or "")
  local gf, ga = g1, g2
  if not home then gf, ga = g2, g1 end
  local r = { when = when, home = home, opp = oppName, tla = tla, col = col, gf = gf, ga = ga, fin = fin, live = live,
    res = fin and resultOf(home, g1, g2, s1, s2) or "", lg = tostring(m.leagueShortcut or ""):lower(),
    stale = (not fin) and when < now - LIVE_SEC, oppIcon = opp.teamIconUrl, ownIcon = own.teamIconUrl, ownName = tName(own),
    ownFull = own.teamName or "", oppFull = clean(opp.teamName or "", 60),
    cn = clean((tostring(m.leagueName or ""):gsub("%s*%d%d%d%d[/%-]?%d*%s*$", "")), 40), season = n0(m.leagueSeason),
    cs = clean(type(m.group) == "table" and tostring(m.group.groupName or "") or "", 30) }
  if home and type(m.location) == "table" then r.venue = clean(m.location.locationStadium or "", 35) end
  if not live then r.gf, r.ga = fin and gf or 0, fin and ga or 0 end
  return r
end

-- Aus den Spielen des Vereins die drei Listen bauen: letzte 5 (aufsteigend), naechste 3, naechstes Spiel ueberhaupt (Widget).
-- inLg(r) entscheidet, ob ein Spiel zum gewaehlten Wettbewerb gehoert.
local function pickMatches(ms, inLg)
  table.sort(ms, function(a, b) return a.when < b.when end)
  local last, nxt, wn = {}, {}, nil
  for _, r in ipairs(ms) do
    if not r.fin and not r.stale and wn == nil then wn = r end
    if inLg(r) then
      if r.fin then
        last[#last + 1] = r
        if #last > 5 then table.remove(last, 1) end
      elseif not r.stale and #nxt < 3 then
        nxt[#nxt + 1] = r
      end
    end
  end
  return last, nxt, wn
end

-- Widget-Spiel aus einem anderen Wettbewerb: Platz und Punkte dort (nur wenn der Wettbewerb eine Tabelle hat, ein Abruf)
local function wnTable(wn, id, lgShort, now)
  wn.inLg = wn.lg == lgShort
  if wn.inLg or not wn.lg or wn.lg == "" or HTTPN > 4 then return end
  local tb = oGet("getbltable/" .. wn.lg .. "/" .. ((wn.season or 0) > 0 and wn.season or seasonOf(now)), 40000, KEEP_T)
  if not tb then return end
  local i = 0
  eachObj(tb, function(r)
    if n0(r.teamInfoId) > 0 then
      i = i + 1
      if n0(r.teamInfoId) == id then wn.cp, wn.cpt = i, n0(r.points) end
    end
  end)
end

-- Auswahl-Abgleich: Vereinsnummer oder Name (zuerst gleicher Name, dann Namensteil, mindestens 4 Zeichen)
local function teamMatcher(team)
  local id = tonumber(team)
  local want = nk(team)
  local function score(a, b)
    local ka, kb = nk(a), nk(b)
    if want == ka or want == kb then return 2 end
    if #want >= 4 then
      for _, k in ipairs({ ka, kb }) do
        if k ~= "" and (k:find(want, 1, true) or want:find(k, 1, true)) then return 1 end
      end
    end
    return 0
  end
  return id, score
end

-- Farbe als Buchstabe (r b g y k): Abrufcode arbeitet mit Buchstaben, die Zeichenfunktionen mit color.*
local function colLetter(c)
  if type(c) == "string" then return c end
  for k, v in pairs(COLS) do if v == c then return k end end
  return "b"
end

local function mline(k, m)
  return table.concat({ k, m.when, m.home and 1 or 0, m.opp, m.tla, colLetter(m.col), m.gf or 0, m.ga or 0, m.res or "",
    m.live and 1 or 0, m.oppFull or "", m.oppIcon or "", m.cn or "", m.cs or "", m.cp or 0, m.cpt or 0, m.inLg == false and 0 or 1 }, "\t")
end

local function saveData(sig, now, own, tab, last, nxt, wn)
  local out = { table.concat({ "H", sig, now, own.id, own.name, own.tla, colLetter(own.col), own.venue or "", own.pos or 0,
    own.pts or 0, own.full or "", own.icon or "" }, "\t") }
  for _, r in ipairs(tab) do
    out[#out + 1] = table.concat({ "T", r.id, r.name, r.tla, colLetter(r.col), r.pl, r.w, r.d, r.l, r.gf, r.ga, r.pts }, "\t")
  end
  for _, m in ipairs(last) do out[#out + 1] = mline("L", m) end
  for _, m in ipairs(nxt) do out[#out + 1] = mline("N", m) end
  if wn then out[#out + 1] = mline("W", wn) end
  LIVE_NOW = wn ~= nil and wn.live == true and (wn.when or 0) <= now and now - (wn.when or 0) < LIVE_SEC
  return file.write("d", table.concat(out, "\n"))
end

-- Vorgaengerdaten gleicher Auswahl (bei Teilausfall bleiben ihre Spiele stehen)
local function previous(ctx, sig)
  D = nil
  local d = readData(ctx)
  D = nil
  return d
end

-- ---------------------------------------------------------------------------
-- Wappen
-- ---------------------------------------------------------------------------
-- Die Firmware erlaubt je on_fetch hoechstens 6 Netzabrufe (http.get/request/image zusammen, SCRIPT_HTTP_MAX_CALLS), die
-- Datenabrufe davor zaehlen mit. Die Wappen nehmen deshalb nur den Rest (6 - HTTPN) und kommen notfalls ueber mehrere Laeufe.
-- Damit jeder Verein auf Dauer nur EINEN Abruf kostet, merkt sich die App je Verein die gefundene Bildadresse in der Datei "cu"
-- (Zeilen "schluessel<TAB>wert<TAB>tag"; wert = Bildadresse, "#n" = Suche ab Schritt n fortsetzen, "-" = nichts gefunden).
-- Quellen je Verein, die erste, die klappt, wird gemerkt:
--   0) gemerkte Adresse aus "cu"
--   1) Anbieter-Adresse auf Wikimedia (OpenLigaDB) -> PNG-Vorschaubild; PNG von crests.football-data.org
--   2) deutsche Wikipedia, Artikel mit genau dem Vereinsnamen (OpenLigaDB liefert deutsche Namen: "Inter Mailand")
--   3) englische Wikipedia, genauer Artikelname (football-data.org liefert englische Namen)
--   4) Suche englische Wikipedia "<Name> football club", 5) Suche deutsche Wikipedia "<Name> Fussball"
-- Andere Bildadressen der Anbieter (imgur, http://img.uefa.com ...) sind nicht in permissions.net und werden nicht versucht.
local CREST_CALLS = 6 -- Grenze der Firmware je on_fetch
local CU_MAX = 80     -- gemerkte Vereine
local MISS_DAYS = 7   -- "nichts gefunden" gilt so viele Tage, dann neuer Versuch
local WIKI_Q = "/w/api.php?action=query&format=json&redirects=1&prop=pageimages&piprop=thumbnail&pilicense=any&pithumbsize=250"
local WIKI_TITLE = { fkbodoglimt = "FK Bod\195\184/Glimt", bodoglimt = "FK Bod\195\184/Glimt" }
local STOPW = { club = 1, football = 1, verein = 1, team = 1, city = 1, united = 1, sport = 1 }
local IMG_HOSTS = { "upload.wikimedia.org", "crests.football-data.org" }

local CU, CU_ORDER, CU_DIRTY = nil, nil, false

local function urlEnc(t)
  return (t:gsub("[^%w ]", function(c) return string.format("%%%02X", c:byte()) end):gsub(" ", "+"))
end

local function callsLeft() return CREST_CALLS - HTTPN end

local function cuLoad()
  if CU then return end
  CU, CU_ORDER = {}, {}
  local text = file.read("cu") or ""
  for line in text:gmatch("[^\n]+") do
    local f = splitTabs(line)
    if f[1] and f[1] ~= "" and f[2] and f[2] ~= "" and CU[f[1]] == nil then
      CU[f[1]] = { v = f[2], day = tonumber(f[3]) or 0 }
      CU_ORDER[#CU_ORDER + 1] = f[1]
    end
  end
end

local function cuSet(key, v, day)
  if CU[key] == nil then CU_ORDER[#CU_ORDER + 1] = key end
  CU[key] = { v = v, day = day }
  CU_DIRTY = true
end

local function cuDel(key)
  if CU[key] ~= nil then CU[key] = nil; CU_DIRTY = true end
end

local function cuSave()
  if not CU_DIRTY then return end
  local keep = {}
  for _, k in ipairs(CU_ORDER) do if CU[k] then keep[#keep + 1] = k end end
  local from = math.max(1, #keep - CU_MAX + 1) -- aelteste Eintraege fallen heraus
  local out = {}
  for i = from, #keep do
    local e = CU[keep[i]]
    out[#out + 1] = keep[i] .. "\t" .. e.v .. "\t" .. tostring(e.day)
  end
  file.write("cu", table.concat(out, "\n"))
  CU_DIRTY = false
end

-- Bildadresse des Anbieters, die direkt geladen werden darf (https, Host in permissions.net, PNG/JPEG); nil = nicht ladbar
local function providerImg(url)
  if type(url) ~= "string" or url == "" then return nil end
  local w = crestUrl(url, 250)
  if w then return w end
  local host = url:match("^https://([^/:]+)")
  if not host then return nil end
  host = host:lower()
  local okHost = false
  for _, h in ipairs(IMG_HOSTS) do if host == h then okHost = true end end
  local l = url:lower()
  if okHost and (l:find("%.png$") or l:find("%.png%?") or l:find("%.jpe?g$")) then return url end
  return nil
end

-- Markante Namenswoerter (klein, ohne Umlaute, mind. 4 Zeichen, ohne Fuellwoerter) und das laengste davon
local function nameWords(name)
  local words, longest = {}, ""
  for w in name:gmatch("[^%s%-%./]+") do
    local l = nk(w)
    if #l >= 4 and not STOPW[l] then
      words[#words + 1] = l
      if #l > #longest then longest = l end
    end
  end
  return words, longest
end

-- Artikelbild aus einer Wikipedia-Antwort waehlen. Geprueft werden Artikeltitel UND Bilddateiname zusammen (nach einer Weiterleitung
-- heisst der Artikel oft anders, z. B. "FC Internazionale Milano" -> "Inter Milan", die Datei "FC_Internazionale_Milano_2021.svg").
-- exact: genauer Titel - das laengste Wort reicht; Suche: zusaetzlich mind. zwei Namenswoerter (bei mehrteiligen Namen).
local function wikiPick(body, words, longest, exact)
  local d = json.decode(body)
  local pages = type(d) == "table" and type(d.query) == "table" and d.query.pages
  if type(pages) ~= "table" then return nil end
  local best, bi = nil, 100000
  for _, p in pairs(pages) do
    local th = type(p) == "table" and type(p.thumbnail) == "table" and p.thumbnail.source
    if type(th) == "string" and type(p.title) == "string" then
      local txt = nk(p.title) .. "|" .. nk(th:match("([^/]+)$") or "")
      local hits = 0
      for _, w in ipairs(words) do if txt:find(w, 1, true) then hits = hits + 1 end end
      local need = exact and 1 or math.min(2, #words)
      local idx = tonumber(p.index) or 0
      if txt:find(longest, 1, true) and hits >= need and idx < bi then best, bi = th, idx end
    end
  end
  return best
end

-- Ein Suchschritt (1 Abruf). Gibt Bildadresse | nil, Fehler, voruebergehend(true/false)
local function wikiStep(step, name, words, longest)
  local multi = #words >= 2 or name:find("%s") ~= nil
  local title = WIKI_TITLE[nk(name)] or name
  local url, exact
  if step == 2 or step == 3 then
    -- Genauer Titel nur bei mehrteiligen Namen: "Heidenheim" allein waere der Ortsartikel mit Stadtwappen
    if not multi then return nil, "uebersprungen", false end
    url = "https://" .. (step == 2 and "de" or "en") .. ".wikipedia.org" .. WIKI_Q .. "&titles=" .. urlEnc(title)
    exact = true
  elseif step == 4 then
    url = "https://en.wikipedia.org" .. WIKI_Q .. "&generator=search&gsrlimit=8&gsrsearch=" .. urlEnc(name .. " football club")
  else
    url = "https://de.wikipedia.org" .. WIKI_Q .. "&generator=search&gsrlimit=8&gsrsearch=" .. urlEnc(name .. " Fussball")
  end
  HTTPN = HTTPN + 1
  local body, err = http.get(url, 24000)
  if not body then return nil, err, true end
  local th = wikiPick(body, words, longest, exact)
  if th then return th end
  return nil, "kein passender Artikel", false
end

-- Fehler eines Bild-Abrufs endgueltig (Adresse taugt nicht) oder voruebergehend (Netz, Speicher, Abrufgrenze)?
local function permanentErr(e)
  e = tostring(e or ""):lower()
  return e:find("http 40", 1, true) ~= nil or e:find("http 410", 1, true) ~= nil or e:find("jpeg noch png", 1, true) ~= nil
    or e:find("dekodier", 1, true) ~= nil or e:find("decode", 1, true) ~= nil or e:find("zu gross", 1, true) ~= nil
    or e:find("format", 1, true) ~= nil or e:find("permissions.net", 1, true) ~= nil or e:find("nur https", 1, true) ~= nil
end

local function crestFail(ctx, name, err)
  log("Fussball: Wappen (" .. name .. "): " .. tostring(err))
  ctx.data.set("ie", name:sub(1, 24) .. ": " .. tostring(err):sub(1, 70)) -- im Display sichtbar (Diagnose)
end

-- Laedt das Wappen eines Vereins in den Bild-Slot (w x h). Gibt nichts zurueck; Erfolg steht in ctx.data "im_<slot>".
local function loadCrest(ctx, slot, url, full, short, w, h, day)
  local name = cname(full, short)
  local key = nk(name)
  if key == "" then return end
  local tok = key .. w
  if ctx.data.get("im_" .. slot) == tok and draw.image_size(slot) ~= nil then return end
  local e = CU[key]
  if e and e.v == "-" and day - e.day < MISS_DAYS then return end -- kuerzlich nichts gefunden: Kuerzel-Wappen
  if callsLeft() < 1 then log("Fussball: Wappen " .. slot .. " (" .. name .. "): keine Abrufe mehr frei, naechster Lauf") return end
  log("Fussball: Wappen " .. slot .. " (" .. name .. ") wird geladen, frei " .. callsLeft())

  -- Bild laden; true = geladen, false + permanent? = Fehler
  local function img(u)
    HTTPN = HTTPN + 1
    local good, err = http.image(u, slot, w, h)
    log("Fussball: Wappen " .. slot .. " " .. u:sub(1, 90) .. " -> " .. tostring(good) .. (good and "" or (" " .. tostring(err))))
    if good == true then
      ctx.data.set("im_" .. slot, tok)
      cuSet(key, u, day)
      return true
    end
    return false, permanentErr(err), err
  end

  -- 0) gemerkte Adresse
  if e and e.v:sub(1, 8) == "https://" then
    local good, perm, err = img(e.v)
    if good then return end
    if not perm then crestFail(ctx, name, err) return end -- Netzfehler: Adresse behalten, spaeter erneut
    cuDel(key) -- Adresse taugt nicht mehr: neu suchen
    e = nil
  end
  -- 1) Bildadresse des Anbieters (nur beim ersten Suchschritt; "#n" = weiter bei Schritt n)
  local step = 1
  if e and e.v:sub(1, 1) == "#" then step = tonumber(e.v:sub(2)) or 1 end
  if e and e.v == "-" then step = 1 end
  if step <= 1 then
    local pu = providerImg(url)
    if pu then
      if callsLeft() < 1 then return end
      local good, perm, err = img(pu)
      if good then return end
      if not perm then crestFail(ctx, name, err) return end
    elseif url and url ~= "" then
      log("Fussball: Wappen " .. slot .. " (" .. name .. "): Anbieter-Bild nicht ladbar (" .. tostring(url):sub(1, 60) .. ")")
    end
    step = 2
  end
  -- 2..5) Wikipedia; der erreichte Schritt wird gemerkt, damit ein knappes Budget den naechsten Lauf nicht von vorn beginnen laesst
  local words, longest = nameWords(name)
  if longest == "" then cuSet(key, "-", day); crestFail(ctx, name, "kein Suchwort") return end
  while step <= 5 do
    if callsLeft() < 1 then cuSet(key, "#" .. step, day) return end
    local th, err, transient = wikiStep(step, name, words, longest)
    if th then
      if callsLeft() < 1 then -- Adresse gefunden, Bild im naechsten Lauf (1 Abruf)
        cuSet(key, th, day)
        log("Fussball: Wappen " .. slot .. " (" .. name .. "): Adresse gefunden, Bild folgt im naechsten Lauf")
        return
      end
      local good, perm, ierr = img(th)
      if good then return end
      if not perm then cuSet(key, th, day); crestFail(ctx, name, ierr) return end
      log("Fussball: Wappen " .. slot .. " (" .. name .. "): Wikipedia-Bild unbrauchbar, naechste Quelle")
    elseif transient then
      cuSet(key, "#" .. step, day)
      crestFail(ctx, name, err)
      return
    end
    step = step + 1
  end
  cuSet(key, "-", day) -- nirgends gefunden: Kuerzel-Wappen, neuer Versuch nach MISS_DAYS Tagen
  crestFail(ctx, name, "kein Wappen gefunden")
end

-- Laedt die fehlenden Wappen aus den gespeicherten Daten (nach jedem Abruf und beim Oeffnen der App).
-- Reihenfolge = Wichtigkeit: im Dashboard zuerst die beiden Widget-Wappen, dann die der App-Seite.
local function loadCrests(ctx, now)
  if ctx.cfg.crests == false or now == nil then return end
  D = nil
  log("Fussball: Wappen laden: Ansicht " .. tostring(ctx.view) .. ", geoeffnet " .. tostring(ctx.opened) .. ", Stil " .. tostring(ctx.cfg.style) .. ", Abrufe frei " .. callsLeft())
  local d = readData(ctx)
  if not d or not d.own then log("Fussball: Wappen: keine Daten") return end
  local day = now // 86400
  -- Reste der alten Wappen-Logik (bis 1.3) aus ctx.data entfernen: hoechstens 16 Schluessel je App
  for _, k in ipairs({ "imf", "imt_wown", "imt_wopp", "imt_own", "imt_opp", "imt_owns" }) do
    if ctx.data.get(k) ~= nil then ctx.data.set(k, nil) end
  end
  cuLoad()
  local own = d.own
  local m = d.nxt[1]
  -- Spiel des Widgets wie in on_widget: alle Wettbewerbe nur mit dem Schalter wAllComps, sonst das naechste Ligaspiel
  local wm = (ctx.cfg.wAllComps == true and d.wnext) or m
  local widgetFirst = ctx.view == "dashboard"
  -- kein Entweder-oder: Die Firmware meldet ctx.view = "dashboard", sobald das Geraet nicht im Akku-Zyklus laeuft - auch dann,
  -- wenn die App angezeigt wird. Deshalb immer beide Gruppen, nur die Reihenfolge haengt an der Ansicht.
  local function widget()
    if wm then
      loadCrest(ctx, "wown", own.icon, own.full, own.name, 60, 40, day)
      loadCrest(ctx, "wopp", wm.oppIcon, wm.oppFull, wm.opp, 60, 40, day)
    end
  end
  local function page()
    if ctx.cfg.style == "compact" then
      loadCrest(ctx, "owns", own.icon, own.full, own.name, 44, 26, day)
    else -- cards, relief, klar und alle anderen Stile zeigen die grossen Wappen
      loadCrest(ctx, "own", own.icon, own.full, own.name, 203, 135, day)
      if m then loadCrest(ctx, "opp", m.oppIcon, m.oppFull, m.opp, 203, 135, day) end
    end
  end
  if widgetFirst then widget(); page() else page(); widget() end
  cuSave()
end

-- OpenLigaDB: Liga mit Tabelle (Bundesliga, 2. Bundesliga, 3. Liga)
local function fetchOLeague(ctx, code, lg, team, now, sig)
  local season = seasonOf(now)
  local body, err = oGet("getbltable/" .. lg.o .. "/" .. season, 40000, KEEP_T)
  if not body then return false, "tab" end
  local rows, id, score = {}, teamMatcher(team)
  local best, bestScore = nil, 0
  eachObj(body, function(r)
    if n0(r.teamInfoId) > 0 then
      local nm = clean(r.shortName or "", 25)
      if nm == "" then nm = clean(r.teamName or "", 25) end
      local tla, col = crestOf(code, nm, r.teamName or "")
      local row = { id = n0(r.teamInfoId), pos = #rows + 1, name = nm, full = clean(r.teamName or "", 60), tla = tla, col = col, pl = n0(r.matches), w = n0(r.won),
        d = n0(r.draw), l = n0(r.lost), gf = n0(r.goals), ga = n0(r.opponentGoals), pts = n0(r.points), icon = r.teamIconUrl }
      rows[#rows + 1] = row
      if not id then
        local s = score(r.teamName, r.shortName)
        if s > bestScore then best, bestScore = row, s end
      end
    end
  end)
  if #rows == 0 then return false, "notab" end
  local own
  if id then
    for _, r in ipairs(rows) do if r.id == id then own = r end end
  else
    own = best
    id = own and own.id
  end
  if not id then return false, "noteam" end
  local old = previous(ctx, sig)
  local ownInfo = own and { id = id, name = own.name, tla = own.tla, col = own.col, pos = own.pos, pts = own.pts, full = own.full, icon = own.icon }
    or { id = id, name = "", tla = "", col = "b", pos = 0, pts = 0 }
  local last, nxt, wn
  -- Zwei kleine Abfragen statt einer grossen (16 Wochen zurueck + 6 voraus, ~30 KB): bricht die Verbindung mitten in der Antwort ab,
  -- fehlten sonst genau die letzten Eintraege, also die anstehenden Spiele. Zukunft zuerst.
  -- Vereine mit vielen Wettbewerben (Dortmund: Liga, Pokal, Champions League, Frauen-Teams mit gleicher Vereinsnummer) liefern fuer 12 Wochen
  -- schon ~60 KB roh, darum enge Fenster; fehlende aeltere Spiele ergaenzt der Stand vom letzten erfolgreichen Abruf (siehe unten).
  local fbody = oGet("getmatchesbyteamid/" .. id .. "/0/3", 24000, KEEP_M, SKIP_M)
  local pbody = oGet("getmatchesbyteamid/" .. id .. "/7/0", 40000, KEEP_M, SKIP_M)
  local oppIcon, ownIcon
  if fbody or pbody then
    local ms = {}
    local got = {}
    for _, body in ipairs({ fbody or "", pbody or "" }) do
      eachObj(body, function(m)
        local r = oMatch(code, m, id, now)
        if r and not got[r.when .. r.opp] then got[r.when .. r.opp] = true; ms[#ms + 1] = r end
      end)
    end
    if old then -- fruehere Ergebnisse dieser Auswahl bleiben erhalten, auch wenn sie aus dem Zeitfenster gerutscht sind
      for _, o in ipairs(old.last) do
        if not got[o.when .. o.opp] then
          got[o.when .. o.opp] = true
          o.fin, o.stale, o.lg = true, false, lg.o
          ms[#ms + 1] = o
        end
      end
    end
    local want = lg.o
    last, nxt, wn = pickMatches(ms, function(r) return r.lg == want end)
    if #nxt == 0 then
      -- Nichts Anstehendes gefunden: ueber den Spieltag nachfragen (anderer Abruf als die Zeitfenster-Abfrage oben)
      local seen = {}
      for _, r in ipairs(ms) do seen[r.when .. r.opp] = true end
      local added = 0
      local function addFrom(body)
        eachObj(body, function(m)
          local r = oMatch(code, m, id, now)
          if r and not seen[r.when .. r.opp] then seen[r.when .. r.opp] = true; ms[#ms + 1] = r; added = added + 1 end
        end)
      end
      local season = seasonOf(now)
      local cg = HTTPN < 5 and oGet("getcurrentgroup/" .. want, 2000) or nil
      local gno = cg and tonumber(cg:match('"groupOrderID"%s*:%s*(%d+)'))
      if gno then
        for g = gno, gno + 1 do
          if HTTPN >= 6 then break end
          local gb = oGet("getmatchdata/" .. want .. "/" .. season .. "/" .. g, 24000, KEEP_M, SKIP_M)
          if gb then addFrom(gb) end
          last, nxt, wn = pickMatches(ms, function(r) return r.lg == want end)
          if #nxt > 0 then break end
        end
      end
      local lgs = {}
      for _, r in ipairs(ms) do if not r.fin then lgs[#lgs + 1] = r.lg end end
      log("Fussball: keine anstehenden Spiele im Zeitfenster (" .. #ms .. " Spiele, Spieltag " .. tostring(gno) .. " +" .. added
        .. ", offene Ligen: " .. table.concat(lgs, ",") .. ", erwartet " .. tostring(want) .. ", jetzt anstehend " .. #nxt .. ")")
      last, nxt, wn = pickMatches(ms, function(r) return r.lg == want end)
      if #nxt == 0 and wn then nxt[1] = wn end -- Liga-Kennung passt nicht: lieber das naechste Spiel anzeigen als keins
    end
    for _, r in ipairs(ms) do
      if r.venue and r.venue ~= "" and ownInfo.venue == nil then ownInfo.venue = r.venue end
      if ownInfo.name == "" then ownInfo.name = r.ownName; ownInfo.tla, ownInfo.col = crestOf(code, r.ownName, r.ownFull) end
      if (ownInfo.full or "") == "" then ownInfo.full = clean(r.ownFull or "", 60) end
      ownIcon = ownIcon or r.ownIcon
    end
    if nxt[1] then oppIcon = nxt[1].oppIcon end
  elseif old then
    last, nxt, wn = old.last, old.nxt, old.wnext
    if old.own.venue ~= "" then ownInfo.venue = old.own.venue end
  else
    return false, "net" -- Spiele nicht geladen und nichts Altes da: nicht als leere Daten speichern
  end
  if wn and wn.lg then wnTable(wn, id, lg.o, now) end
  ownInfo.icon = own and own.icon or ownIcon
  local ok = saveData(sig, now, ownInfo, rows, last, nxt, wn)
  if ok ~= true then return false, "net" end
  return true
end

-- OpenLigaDB: DFB-Pokal (alle Spiele der Saison; auf dem Geraet bleiben die des Vereins)
local function fetchOCup(ctx, code, lg, team, now, sig)
  local season = seasonOf(now)
  local body = oGet("getmatchdata/" .. lg.o .. "/" .. season, 60000, KEEP_M, SKIP_M)
  if not body then return false, "mat" end
  local id, score = teamMatcher(team)
  if not id then
    local best, bestScore = nil, 0
    eachObj(body, function(m)
      for _, t in ipairs({ m.team1 or {}, m.team2 or {} }) do
        local s = score(t.teamName, t.shortName)
        if s > bestScore then best, bestScore = n0(t.teamId), s end
      end
    end)
    id = best
  end
  if not id or id == 0 then
    if body:find("%b{}") then return false, "noteam" end
    return false, "nomatch"
  end
  local ms = {}
  eachObj(body, function(m)
    local r = oMatch(code, m, id, now)
    if r then ms[#ms + 1] = r end
  end)
  if #ms == 0 and not body:find("%b{}") then return false, "nomatch" end
  -- Spiele der anderen Wettbewerbe fuers Widget: 1 Woche zurueck bis 8 Wochen voraus
  local wbody = oGet("getmatchesbyteamid/" .. id .. "/1/8", 48000, KEEP_M, SKIP_M)
  local all = {}
  for _, r in ipairs(ms) do all[#all + 1] = r end
  if wbody then
    eachObj(wbody, function(m)
      local r = oMatch(code, m, id, now)
      if r then all[#all + 1] = r end
    end)
  end
  local last, nxt = pickMatches(ms, function() return true end)
  local _, _, wn = pickMatches(all, function() return false end)
  if wn and wn.lg then wnTable(wn, id, lg.o, now) end
  local ownInfo = { id = id, name = "", tla = "", col = "b", pos = 0, pts = 0 }
  local ownIcon
  for _, r in ipairs(ms) do
    if ownInfo.name == "" then ownInfo.name = r.ownName; ownInfo.tla, ownInfo.col = crestOf(code, r.ownName, r.ownFull); ownInfo.full = clean(r.ownFull or "", 60) end
    if r.venue and r.venue ~= "" and ownInfo.venue == nil then ownInfo.venue = r.venue end
    ownIcon = ownIcon or r.ownIcon
  end
  if ownInfo.name == "" then return false, "nomatch" end
  ownInfo.icon = ownIcon
  if saveData(sig, now, ownInfo, {}, last, nxt, wn) ~= true then return false, "net" end
  return true
end

-- Runde/Spieltag eines football-data.org-Spiels: Liga- und Ligaphase als "MD<n>", sonst der Stufen-Code (LAST_16 ...)
local function fdStage(m)
  local stg = tostring(m.stage or "")
  if stg == "" or stg == "REGULAR_SEASON" or stg == "LEAGUE_STAGE" then
    return n0(m.matchday) > 0 and ("MD" .. n0(m.matchday)) or ""
  end
  return stg
end

-- football-data.org: Tabelle + Spiele des Vereins (Schluessel im Header X-Auth-Token)
local function fetchF(ctx, code, lg, team, now, sig)
  local key = clean(ctx.cfg.apiKey or "", 80)
  if key == "" then return false, "nokey" end
  local body, err = fdGet("competitions/" .. code .. "/standings", key, 60000, KEEP_FS, SKIP_FS)
  if not body then return false, err end
  local at = body:find('"type":"TOTAL"', 1, true) or 1
  local arr = body:match('"table":(%b[])', at)
  if not arr then return false, "notab" end
  local rows, id, score = {}, teamMatcher(team)
  local best, bestScore = nil, 0
  eachObj(arr, function(r)
    local t = type(r.team) == "table" and r.team or {}
    if n0(t.id) > 0 then
      local nm = clean(t.shortName or "", 25)
      if nm == "" then nm = clean(t.name or "", 25) end
      local tla, col = crestOf(code, nm, t.name or "", clean(t.tla or "", 3))
      local row = { id = n0(t.id), pos = n0(r.position) > 0 and n0(r.position) or #rows + 1, name = nm, tla = tla, col = col,
        full = clean(t.name or "", 60), icon = type(t.crest) == "string" and t.crest or nil,
        pl = n0(r.playedGames), w = n0(r.won), d = n0(r.draw), l = n0(r.lost), gf = n0(r.goalsFor), ga = n0(r.goalsAgainst),
        pts = n0(r.points) }
      rows[#rows + 1] = row
      if not id then
        local s = score(t.name, t.shortName)
        if s > bestScore then best, bestScore = row, s end
      end
    end
  end)
  if #rows == 0 then return false, "notab" end
  local own
  if id then
    for _, r in ipairs(rows) do if r.id == id then own = r end end
  else
    own = best
    id = own and own.id
  end
  if not id then return false, "noteam" end
  local ownInfo = own and { id = id, name = own.name, tla = own.tla, col = own.col, pos = own.pos, pts = own.pts, full = own.full, icon = own.icon }
    or { id = id, name = "", tla = "", col = "b", pos = 0, pts = 0 }
  local old = previous(ctx, sig)
  local last, nxt, wn
  local url = "teams/" .. id .. "/matches?dateFrom=" .. isoDay(now - 60 * 86400) .. "&dateTo=" .. isoDay(now + 90 * 86400)
  local mbody = fdGet(url, key, 64000, KEEP_FM, SKIP_FM)
  local marr = mbody and mbody:match('"matches":(%b[])')
  if marr then
    local ms = {}
    eachObj(marr, function(m)
      local ht, at2 = type(m.homeTeam) == "table" and m.homeTeam or {}, type(m.awayTeam) == "table" and m.awayTeam or {}
      local when = parseIso(m.utcDate)
      local st = tostring(m.status or "")
      local fin = st == "FINISHED"
      local live = st == "IN_PLAY" or st == "PAUSED"
      if when and (fin or live or st == "SCHEDULED" or st == "TIMED") then
        local home = n0(ht.id) == id
        local opp = home and at2 or ht
        local oppName = clean(opp.shortName or "", 25)
        if oppName == "" then oppName = clean(opp.name or "", 25) end
        local tla, col = crestOf(code, oppName, opp.name or "", clean(opp.tla or "", 3))
        local sc = type(m.score) == "table" and m.score or {}
        local ft = type(sc.fullTime) == "table" and sc.fullTime or {}
        local gh, ga = n0(ft.home), n0(ft.away)
        local gf, gaa = gh, ga
        if not home then gf, gaa = ga, gh end
        local res = ""
        if fin then
          local w = tostring(sc.winner or "")
          if w == "DRAW" then res = "D"
          elseif w == "HOME_TEAM" or w == "AWAY_TEAM" then res = ((w == "HOME_TEAM") == home) and "W" or "L"
          else res = gf > gaa and "W" or (gf < gaa and "L" or "D") end
        end
        local comp = type(m.competition) == "table" and tostring(m.competition.code or "") or ""
        ms[#ms + 1] = { when = when, home = home, opp = oppName, tla = tla, col = col, gf = (fin or live) and gf or 0,
          oppFull = clean(opp.name or "", 60), oppIcon = type(opp.crest) == "string" and opp.crest or nil,
          ga = (fin or live) and gaa or 0, fin = fin, live = live, res = res, comp = comp, stale = false,
          cn = type(m.competition) == "table" and clean(tostring(m.competition.name or ""), 40) or "",
          cs = fdStage(m) }
      end
    end)
    last, nxt, wn = pickMatches(ms, function(r) return r.comp == "" or r.comp == code end)
    if wn then
      wn.inLg = wn.comp == "" or wn.comp == code
      if not wn.inLg and HTTPN < 5 then
        local sb = fdGet("competitions/" .. wn.comp .. "/standings", key, 60000, KEEP_FS, SKIP_FS)
        local at2 = sb and sb:find('"type":"TOTAL"', 1, true) or 1
        local arr2 = sb and sb:match('"table":(%b[])', at2)
        if arr2 then
          eachObj(arr2, function(r)
            local t = type(r.team) == "table" and r.team or {}
            if n0(t.id) == id then wn.cp, wn.cpt = n0(r.position), n0(r.points) end
          end)
        end
      end
    end
  elseif old then
    last, nxt, wn = old.last, old.nxt, old.wnext
  else
    return false, "net"
  end
  if saveData(sig, now, ownInfo, rows, last, nxt, wn) ~= true then return false, "net" end
  return true
end

function on_fetch(ctx)
  EN = ctx.lang == "en"
  NET = 0
  HTTPN = 0
  LIVE_NOW = false
  D, OFF_NOW = nil, nil
  if ctx.opened then
    -- App gerade geoeffnet, Daten noch frisch: nur die Wappen nachladen, bevor gezeichnet wird
    local now = time.now()
    if now and now > 1700000000 then loadCrests(ctx, now) end
    return true
  end
  local code, lg, team, sig = cfgOf(ctx)
  if team == "" then return true end -- noch kein Verein gewaehlt: nichts zu holen
  local now = time.now()
  local ok, err
  if now == nil or now < 1700000000 then
    ok, err = false, "time" -- Uhr noch nicht synchron
  elseif lg.o then
    if lg.c then ok, err = fetchOCup(ctx, code, lg, team, now, sig) else ok, err = fetchOLeague(ctx, code, lg, team, now, sig) end
  else
    ok, err = fetchF(ctx, code, lg, team, now, sig)
  end
  if not ok then
    file.write("e", err or "net")
    return false
  end
  file.write("e", "")
  -- Kein kommendes Spiel mehr bekannt (Sommerpause, Saisonende): Widget pausieren - in einem Wechsel-Platz zeigt das Dashboard
  -- dann die anderen Widgets. Sobald der neue Spielplan ein Spiel liefert, endet die Pause.
  D = nil
  local dd = readData(ctx)
  -- wie on_widget: ohne Schalter "alle Wettbewerbe" zaehlt nur das naechste Ligaspiel
  ctx.data.set("wIdle", dd and dd.nxt[1] == nil and (ctx.cfg.wAllComps ~= true or dd.wnext == nil) or false)
  D = nil
  if ctx.view == "dashboard" then liveTick(ctx, LIVE_NOW) end
  loadCrests(ctx, now) -- Nach JEDEM Abruf (auch football-data.org), wie die eingebaute App
  return true
end

-- Knopf "Vereine laden": Vereinsliste der gewaehlten Liga als Auswahlliste (Wert = Vereinsnummer)
function on_action(ctx, name)
  EN = ctx.lang == "en"
  NET = 0
  local code, lg = cfgOf(ctx)
  local now = time.now()
  local function fail(de, en) return { ok = false, message = T(de, en) } end
  if now == nil or now < 1700000000 then return fail("Uhrzeit noch nicht synchronisiert.", "Time not synced yet.") end
  local list = {}
  if lg.o then
    local body = oGet("getavailableteams/" .. lg.o .. "/" .. seasonOf(now), 30000, { "teamId", "teamName", "shortName" })
    if not body then return fail("Vereinsliste konnte nicht geladen werden.", "Club list could not be loaded.") end
    ASSET = asset.read("crests") or ""
    eachObj(body, function(t)
      local nm = tName(t)
      if n0(t.teamId) > 0 and nm ~= "" then
        local known = ASSET:find("\nn|[^\n]-," .. nk(nm) .. ",") or ASSET:find("\nn|[^\n]-," .. nk(t.teamName) .. ",")
        list[#list + 1] = { id = tostring(n0(t.teamId)), name = nm, known = known ~= nil }
      end
    end)
  else
    local key = clean(ctx.cfg.apiKey or "", 80)
    if key == "" then return fail("Zuerst den football-data.org-Zugangsschlüssel eintragen.", "Enter the football-data.org access key first.") end
    local body, err = fdGet("competitions/" .. code .. "/teams", key, 40000, { "id", "name", "shortName" }, { "area", "season", "competition", "filters" })
    if not body then
      if err == "key" then return fail("Zugangsschlüssel ungültig oder Liga nicht im Tarif.", "access key invalid or league not in your plan.") end
      return fail("Vereinsliste konnte nicht geladen werden.", "Club list could not be loaded.")
    end
    local arr = body:match('"teams":(%b[])')
    if arr then
      eachObj(arr, function(t)
        local nm = clean(t.shortName or "", 25)
        if nm == "" then nm = clean(t.name or "", 25) end
        if n0(t.id) > 0 and nm ~= "" then list[#list + 1] = { id = tostring(n0(t.id)), name = nm, known = true } end
      end)
    end
  end
  if #list == 0 then return fail("Die Datenquelle hat keine Vereine geliefert.", "The data source returned no clubs.") end
  -- Bekannte Vereine (Bundesliga bis 3. Liga) zuerst, dann alphabetisch; die Auswahlliste fasst hoechstens 40
  table.sort(list, function(a, b)
    if a.known ~= b.known then return a.known end
    return a.name:lower() < b.name:lower()
  end)
  local total, options = #list, {}
  for i = 1, math.min(total, 40) do options[i] = { value = list[i].id, label = list[i].name } end
  table.sort(options, function(a, b) return a.label:lower() < b.label:lower() end)
  local msg = T(total .. " Vereine geladen.", total .. " clubs loaded.")
  if total > 40 then msg = T("40 von " .. total .. " Vereinen angezeigt.", "Showing 40 of " .. total .. " clubs.") end
  return { ok = true, message = msg, options = options }
end

-- ---------------------------------------------------------------------------
-- Zeichnen
-- ---------------------------------------------------------------------------

local function bg(c) return c == color.YELLOW and color.BLACK or color.WHITE end

-- Kuerzel-Wappen als farbige, abgerundete Kachel (size: Schriftstufe 7, 9 oder 18)
local function badge(x, y, w, h, tla, col, size)
  draw.rect(x, y, w, h, col, true, math.min(h // 4, 10))
  local f, off = "small", 5
  if size >= 18 then f, off = "large", 9 elseif size >= 9 then f, off = "normal", 6 end
  draw.text(x + w // 2, y + h // 2 + off, (tla ~= nil and tla ~= "") and tla or "?", f, bg(col), "center")
end

-- Grosses Wappen: geladenes Wiki-Wappen (Bild) in der Box zentriert, sonst Kuerzel-Wappen
local function crestBig(ctx, x, y, w, h, tla, col, slot, name, size)
  local iw, ih = draw.image_size(slot)
  if iw and ctx.data.get("im_" .. slot) == nk(name) .. (slot == "owns" and 44 or 203) then
    draw.image(slot, x + (w - iw) // 2, y + (h - ih) // 2)
    return
  end
  badge(x, y, w, h, tla, col, size)
end

local function resColor(r)
  if r == "W" then return color.GREEN elseif r == "D" then return color.YELLOW elseif r == "L" then return color.RED end
  return color.BLACK
end

local function zoneColor(z)
  if z == 1 then return color.BLUE elseif z == 2 then return color.GREEN elseif z == 3 then return color.RED end
  return color.BLACK
end

local function hline(x, y, w, c) draw.rect(x, y, w, 1, c or color.BLACK, true) end

local function centerBounded(s, x, y, minX, maxX, font)
  local w = draw.measure(s, font)
  local l = x - w // 2
  if l + w > maxX then l = maxX - w end
  if l < minX then l = minX end
  draw.text(l, y, s, font, color.BLACK, "left")
end

-- Hinweis mittig (Einrichtung, Laden, Fehler, leer)
local function notice(icon, line1, line2)
  local cx = draw.width // 2
  draw.icon(icon, cx - 24, 170, 48, color.ACCENT)
  draw.text(cx, 260, line1, "normal", color.BLACK, "center")
  if line2 ~= nil then draw.text(cx, 290, line2, "small", color.BLACK, "center") end
end

-- Kleiner Hinweis in einer Karte: Kreis in Akzentfarbe + eine Zeile
local function noticeCompact(cx, y, glyph, text)
  local r = 10
  local tw = draw.measure(text, "normal")
  local cluster = tw + 2 * r + 10
  local ccx = cx - cluster // 2 + r
  draw.circle(ccx, y, r, color.ACCENT, true)
  if glyph == "..." then
    for i = -1, 1 do draw.circle(ccx + i * 5, y, 1, color.WHITE, true) end
  else
    draw.text(ccx, y + 4, glyph, "normal", color.WHITE, "center")
  end
  draw.text(ccx + r + 5 + tw // 2, y + 4, text, "normal", color.BLACK, "center")
end

local ERR = {
  net = { "Nächster Versuch in Kürze.", "Retrying shortly." },
  tab = { "Tabellen-Abruf fehlgeschlagen.", "Standings fetch failed." },
  notab = { "Keine Tabelle in der Antwort.", "No standings in response." },
  mat = { "Spiele-Abruf fehlgeschlagen.", "Matches fetch failed." },
  nomatch = { "Noch keine Spiele für diese Saison.", "No matches for this season yet." },
  time = { "Uhrzeit noch nicht synchronisiert.", "Time not synced yet." },
  noteam = { "Verein nicht gefunden (Liga gewechselt?).", "Club not found (league changed?)." },
  key = { "Zugangsschlüssel ungültig oder Liga nicht im Tarif?", "access key invalid or league not in your plan?" },
  nokey = { "Kein Zugangsschlüssel hinterlegt.", "No access key set." },
  rate = { "Anfragelimit erreicht.", "Rate limit reached." },
}

-- true, wenn statt des Inhalts ein Hinweis gezeichnet wurde (Einrichtung, Laden, Fehler, keine Ligadaten)
local function emptyState(ctx, lg)
  local hint = T("Einstellungen der App „Fußball“", "Settings of the “Football” app")
  if not lg.o and clean(ctx.cfg.apiKey or "", 80) == "" then
    notice("gear", T("Kein football-data.org-Zugangsschlüssel hinterlegt.", "No football-data.org access key set."), hint)
    return true
  end
  if clean(ctx.cfg.team or "", 60) == "" then
    notice("gear", T("Noch kein Verein/Team gewählt.", "No club/team selected yet."), hint)
    return true
  end
  local d = readData(ctx)
  if not d then
    local e = file.read("e")
    if e and e ~= "" then
      local m = ERR[e] or ERR.net
      notice("warning", T("Abruf fehlgeschlagen.", "Fetch failed."), EN and m[2] or m[1])
    else
      notice("clock", T("Wird geladen ...", "Loading ..."))
    end
    return true
  end
  if #d.tab == 0 and not lg.c then
    notice("info", T("Keine Ligadaten gefunden.", "No league data found."))
    return true
  end
  return false
end

local function noTableNotice(lg)
  if not lg.c then return false end
  notice("info", T("Dieser Wettbewerb hat keine Tabelle.", "This competition has no table."),
    T("Spiele siehe Seite „Team“.", "See the Team page for matches."))
  return true
end

local function scoreText(m) return m.gf .. ":" .. m.ga end

local function ownOf(d) return d.own.name, d.own.tla, d.own.col end

-- Team, Bento: Hero-Karte fuers naechste Spiel + 5 Ergebnis-Kacheln
local function teamBento(ctx, lg, d, top)
  local y = top + 2
  local cx = draw.width // 2
  local bottom = draw.height - 14
  local heroX = 20
  local heroW = draw.width - 2 * heroX
  local tall = draw.height > draw.width
  local heroH = tall and 310 or 256
  panel(heroX, y, heroW, heroH, 12)
  local oname, otla, ocol = ownOf(d)
  local nx = d.nxt[1]
  if nx then
    local line = fmtDateTime(nx.when)
    draw.text(cx, y + 28, T(line .. " Uhr", line), "normal", color.BLACK, "center")
    local crestW, crestH = 203, 135
    local crestOff = 150
    if tall then crestW, crestH, crestOff = 150, 100, 64 end
    local crestY = y + 44 + (tall and 24 or 0)
    local lt, lc, ls, ln = otla, ocol, "own", cname(d.own.full, oname)
    local rt, rc, rs, rn = nx.tla, nx.col, "opp", cname(nx.oppFull, nx.opp)
    if not nx.home then lt, lc, ls, ln, rt, rc, rs, rn = rt, rc, rs, rn, lt, lc, ls, ln end
    crestBig(ctx, cx - crestOff - crestW, crestY, crestW, crestH, lt, lc, ls, ln, 18)
    crestBig(ctx, cx + crestOff, crestY, crestW, crestH, rt, rc, rs, rn, 18)
    draw.text(cx, crestY + crestH // 2 + 10, "vs", "large", color.BLACK, "center")
    draw.text(cx - crestOff - crestW // 2, crestY + crestH + (tall and 30 or 16), fit(ln, tall and 200 or 280, "small"), "small", color.BLACK, "center")
    draw.text(cx + crestOff + crestW // 2, crestY + crestH + (tall and 30 or 16), fit(rn, tall and 200 or 280, "small"), "small", color.BLACK, "center")
    if SHOW then draw.text(cx, y + heroH - 51, nx.home and T("Heim", "Home") or T("Auswärts", "Away"), "small", color.BLACK, "center") end
    local venue = ""
    if nx.home and d.own.venue ~= "" then venue = d.own.venue
    elseif not nx.home then venue = T("bei ", "at ") .. nx.opp end
    if SHOW and venue ~= "" then draw.text(cx, y + heroH - 31, venue, "small", color.BLACK, "center") end
  else
    noticeCompact(cx, y + heroH // 2, "-", T("Kein anstehendes Spiel gefunden.", "No upcoming match found."))
  end

  local labelY = y + heroH + 22
  draw.text(heroX, labelY, T("LETZTE 5 SPIELE", "LAST 5 MATCHES"), "small", color.BLACK, "left")
  -- Diagnose: fehlt ein Wappen, steht der Grund klein rechts neben der Ueberschrift
  if ctx.cfg.crests ~= false and (ctx.data.get("im_own") == nil or ctx.data.get("im_opp") == nil) then
    local ie = ctx.data.get("ie")
    if type(ie) ~= "string" or ie == "" then ie = T("noch kein Abruf", "no fetch yet") end
    draw.text(draw.width - heroX, labelY, fit(T("Wappen: ", "Crest: ") .. ie, draw.width - heroX * 2 - 150, "small"), "small", color.BLACK, "right")
  end
  local tilesTop = labelY + 8
  local tileH = math.min(bottom - tilesTop, 128)
  if tall then tileH = 70 end
  if #d.last == 0 then
    noticeCompact(cx, tilesTop + tileH // 2, "-", T("Noch keine Ergebnisse in dieser Saison.", "No results yet this season."))
    return
  end
  local gap = 10
  local tileW = (heroW - 4 * gap) // 5
  for i = 0, #d.last - 1 do
    local m = d.last[#d.last - i]
    local tx = heroX + i * (tileW + gap)
    local rc = resColor(m.res)
    if tall then
      local ty = tilesTop + i * (tileH + 8)
      panel(heroX, ty, heroW, tileH, 10, rc)
      draw.circle(heroX + 26, ty + tileH // 2, 11, rc, true)
      draw.text(heroX + 26, ty + tileH // 2 + 5, m.res, "small", rc == color.YELLOW and color.BLACK or color.WHITE, "center")
      badge(heroX + 50, ty + tileH // 2 - 11, 42, 22, m.tla, m.col, 7)
      local sc = scoreText(m)
      draw.text(heroX + heroW - 16, ty + tileH // 2 + 9, sc, "large", color.BLACK, "right")
      draw.text(heroX + 114, ty + tileH // 2 + 6, fit(m.opp, heroW - 114 - draw.measure(sc, "large") - 36, "normal"), "normal", color.BLACK, "left")
      goto continue
    end
    panel(tx, tilesTop, tileW, tileH, 10, rc)
    draw.circle(tx + 18, tilesTop + 19, 9, rc, true)
    draw.text(tx + 18, tilesTop + 24, m.res, "small", rc == color.YELLOW and color.BLACK or color.WHITE, "center")
    draw.text(tx + 32, tilesTop + 24, fit(m.opp, tileW - 40, "small"), "small", color.BLACK, "left")
    draw.text(tx + tileW // 2, tilesTop + tileH // 2 + 16, scoreText(m), "large", color.BLACK, "center")
    badge(tx + tileW // 2 - 21, tilesTop + tileH - 30, 42, 22, m.tla, m.col, 7)
    ::continue::
  end
end

-- Team, Slate: zwei Spalten (Letzte / Naechste)
local function teamSlate(ctx, lg, d, top)
  local y = top + 6
  local W = draw.width
  local cx = W // 2
  local bottom = draw.height - 14
  local tall = draw.height > draw.width
  local lx0, lx1 = 24, cx - 24
  local rx0, rx1 = cx + 20, W - 24
  local topL, topR = y, y
  local rowH
  if tall then
    lx1, rx0 = W - 24, 24
    local sect = (bottom - y) // 2
    topR = y + sect
    rowH = math.min((sect - 44) // 5, 64)
  else
    draw.rect(cx, y + 4, 1, bottom - y - 8, color.BLACK, true)
    rowH = math.min((bottom - (y + 40)) // 5, 76)
  end
  draw.text(lx0, topL + 18, T("Letzte Spiele", "Last matches"), "normal", color.BLACK, "left")
  draw.text(rx0, topR + 18, T("Nächste Spiele", "Next matches"), "normal", color.BLACK, "left")
  hline(lx0, topL + 28, lx1 - lx0)
  hline(rx0, topR + 28, rx1 - rx0)
  local listTop = topL + 40
  local listTopR = topR + 40
  if #d.last == 0 then
    draw.text(lx0, listTop + 16, T("Noch keine Ergebnisse.", "No results yet."), "small", color.BLACK, "left")
  end
  for i = 0, #d.last - 1 do
    local m = d.last[#d.last - i]
    local rowY = listTop + i * rowH
    local base = rowY + rowH // 2 + 6
    local rc = resColor(m.res)
    draw.circle(lx0 + 8, base - 6, 8, rc, true)
    draw.text(lx0 + 8, base - 1, m.res, "small", rc == color.YELLOW and color.BLACK or color.WHITE, "center")
    badge(lx0 + 26, base - 16, 36, 20, m.tla, m.col, 7)
    local sc = scoreText(m)
    local scoreX = lx1 - draw.measure(sc, "normal") - (tall and 4 or -2) - 22
    local nameX = lx0 + 26 + 36 + (tall and 18 or 8)
    local maxW = scoreX - nameX - 10
    draw.text(nameX, base, maxW > 0 and fit(m.opp, maxW, "normal") or m.opp, "normal", color.BLACK, "left")
    draw.text(scoreX, base, sc, "normal", color.BLACK, "left")
    if i < #d.last - 1 then hline(lx0, rowY + rowH - 2, lx1 - lx0) end
  end
  if #d.nxt == 0 then
    draw.text(rx0, listTopR + 16, T("Keine anstehenden Spiele.", "No upcoming matches."), "small", color.BLACK, "left")
  end
  for i, m in ipairs(d.nxt) do
    local rowY = listTopR + (i - 1) * rowH
    local base = rowY + rowH // 2 - 2
    badge(rx0, base - 16, 36, 20, m.tla, m.col, 7)
    local ds = fmtDate(m.when)
    local dateX = rx1 - 2 - draw.measure(ds, "normal")
    local nameX = rx0 + 36 + (tall and 18 or 8)
    local maxW = dateX - nameX - 10
    draw.text(nameX, base, maxW > 0 and fit(m.opp, maxW, "normal") or m.opp, "normal", color.BLACK, "left")
    draw.text(dateX, base, ds, "normal", color.BLACK, "left")
    local p = localParts(m.when)
    local ha = m.home and T("Heim", "Home") or T("Auswärts", "Away")
    draw.text(nameX, base + 18, string.format(T("%02d:%02d Uhr · %s", "%02d:%02d · %s"), p.hour, p.min, ha), "small", color.BLACK, "left")
    if i < #d.nxt then hline(rx0, rowY + rowH - 2, rx1 - rx0) end
  end
end

-- Team, Nano: Mini-Zeitleiste (letzte Ergebnisse - heute - kommende Spiele)
local function teamNano(ctx, lg, d, top)
  local y = top + 4
  local cx = draw.width // 2
  local oname, otla, ocol = ownOf(d)
  crestBig(ctx, 24, y + 2, 44, 26, otla, ocol, "owns", cname(d.own.full, oname), 9)
  local head = oname
  if d.own.pos > 0 then head = string.format(T("%s · Platz %d · %d Pkt", "%s · Place %d · %d pts"), oname, d.own.pos, d.own.pts) end
  draw.text(24 + 44 + 12, y + 21, head, "normal", color.BLACK, "left")
  local nl, nn = #d.last, #d.nxt
  local count = nl + 1 + nn
  if count < 2 then
    noticeCompact(cx, y + 180, "-", T("Noch keine Spiele gefunden.", "No matches found yet."))
    return
  end
  if draw.height > draw.width then
    local W = draw.width
    local ntop, nbot = y + 52, draw.height - 20
    local rh = math.min(64, (nbot - ntop) // count)
    local lx = 120
    draw.line(lx, ntop + rh // 2, lx, ntop + (count - 1) * rh + rh // 2, color.BLACK)
    for i = 0, count - 1 do
      local cy = ntop + i * rh + rh // 2
      local inner, name, tla, col = "", "", nil, nil
      if i < nl then
        local m = d.last[i + 1]
        draw.circle(lx, cy, 8, resColor(m.res), true)
        inner, name, tla, col = scoreText(m), m.opp, m.tla, m.col
      elseif i == nl then
        draw.circle(lx, cy, 8, color.BLACK, true)
        inner = T("heute", "today")
      else
        local m = d.nxt[i - nl]
        draw.circle(lx, cy, 8, color.BLACK)
        draw.circle(lx, cy, 7, color.BLACK)
        inner, name, tla, col = fmtDate(m.when), m.opp, m.tla, m.col
      end
      draw.text(lx - 20, cy + 7, inner, "normal", color.BLACK, "right")
      if tla then badge(lx + 24, cy - 11, 40, 22, tla, col, 7) end
      if name ~= "" then draw.text(lx + 84, cy + 7, fit(name, W - lx - 84 - 16, "normal"), "normal", color.BLACK, "left") end
    end
    return
  end
  local lineY = 268
  local marginX = 56
  local usable = draw.width - 2 * marginX
  hline(marginX, lineY, usable)
  for i = 0, count - 1 do
    local x = marginX + usable * i // (count - 1)
    local above = i % 2 == 0
    local slotW = usable // (count - 1) + 8
    local inner, name, tla, col = "", "", nil, nil
    if i < nl then
      local m = d.last[i + 1]
      draw.circle(x, lineY, 8, resColor(m.res), true)
      inner, name, tla, col = scoreText(m), m.opp, m.tla, m.col
    elseif i == nl then
      draw.circle(x, lineY, 8, color.BLACK, true)
      inner = T("heute", "today")
    else
      local m = d.nxt[i - nl]
      draw.circle(x, lineY, 8, color.BLACK)
      draw.circle(x, lineY, 7, color.BLACK)
      inner, name, tla, col = fmtDate(m.when), m.opp, m.tla, m.col
    end
    if name ~= "" then name = fit(name, slotW, "small") end
    local minX, maxX = 4, draw.width - 4
    if above then
      centerBounded(inner, x, lineY - 26, minX, maxX, "small")
      if name ~= "" then centerBounded(name, x, lineY - 46, minX, maxX, "small") end
      if tla then badge(x - 17, lineY - 84, 34, 18, tla, col, 7) end
    else
      centerBounded(inner, x, lineY + 32, minX, maxX, "small")
      if name ~= "" then centerBounded(name, x, lineY + 52, minX, maxX, "small") end
      if tla then badge(x - 17, lineY + 64, 34, 18, tla, col, 7) end
    end
  end
end

-- Tabellenzone eines Platzes (1/2 oben, 3 Abstieg, 0 keine)
local function zoneOf(lg, n, pos)
  local z1, z2, rel = lg.z[1], lg.z[2], lg.z[3]
  if n == 0 or (z1 == 0 and z2 == 0 and rel == 0) then return 0 end
  if pos <= z1 then return 1 end
  if pos <= z1 + z2 then return 2 end
  if pos > n - rel then return 3 end
  return 0
end

local function zoneLabel(lg, z)
  if z == 1 then return lg.l1 and (EN and lg.l1[2] or lg.l1[1]) or "" end
  if z == 2 then return lg.l2 and (EN and lg.l2[2] or lg.l2[1]) or "" end
  if z == 3 then return T("Abstieg", "Relegation") end
  return ""
end

-- Sichtbares Tabellenfenster: um den eigenen Verein zentriert, wenn nicht alles passt
local function windowStart(d, maxRows)
  local n = #d.tab
  if n <= maxRows then return 0 end
  local own = -1
  for i, r in ipairs(d.tab) do if r.id == d.own.id then own = i - 1; break end end
  if own < 0 or own < maxRows then return 0 end
  local start = own - maxRows // 2
  if start + maxRows > n then start = n - maxRows end
  if start < 0 then start = 0 end
  return start
end

-- rechte Spaltenkanten S/U/N/TORE/PKT, gemessen mit der Zeilenschrift
local function tableCols(d, font)
  local right = draw.width - 24
  local dW = draw.measure("88", font)
  local toreW = dW
  for _, r in ipairs(d.tab) do toreW = math.max(toreW, draw.measure(r.gf .. ":" .. r.ga, font)) end
  local c = {}
  c.pkt = right
  c.tore = c.pkt - draw.measure("888", font) - 26
  c.n = c.tore - toreW - 24
  c.u = c.n - dW - 12
  c.s = c.u - dW - 12
  c.nameRight = c.s - dW - 16
  return c
end

local function headerRow(c, base)
  draw.text(c.s, base, T("S", "W"), "small", color.BLACK, "right")
  draw.text(c.u, base, T("U", "D"), "small", color.BLACK, "right")
  draw.text(c.n, base, T("N", "L"), "small", color.BLACK, "right")
  draw.text(c.tore, base, T("TORE", "GOALS"), "small", color.BLACK, "right")
  draw.text(c.pkt, base, T("PKT", "PTS"), "small", color.BLACK, "right")
end

local function rowNumbers(r, c, base, font)
  draw.text(c.s, base, tostring(r.w), font, color.BLACK, "right")
  draw.text(c.u, base, tostring(r.d), font, color.BLACK, "right")
  draw.text(c.n, base, tostring(r.l), font, color.BLACK, "right")
  draw.text(c.tore, base, r.gf .. ":" .. r.ga, font, color.BLACK, "right")
  draw.text(c.pkt, base, tostring(r.pts), font, color.BLACK, "right")
end

local function windowHint(d, cx, y, start, shown)
  if start == 0 and shown >= #d.tab then return end
  draw.text(cx, y, string.format(T("Plätze %d-%d von %d", "Places %d-%d of %d"), start + 1, start + shown, #d.tab), "small", color.BLACK, "center")
end

-- schlanker Umbruch fuer das Hochformat (ohne die ganze ui-Bibliothek, Speicher)
local function wrapLines(s, width, font, maxLines)
  local lines, line = {}, ""
  for word in s:gmatch("%S+") do
    local try = line == "" and word or (line .. " " .. word)
    if line == "" or draw.measure(try, font) <= width then line = try
    else
      lines[#lines + 1] = line
      line = word
      if #lines == maxLines then break end
    end
  end
  if #lines < maxLines and line ~= "" then lines[#lines + 1] = line end
  return lines
end

-- Hochformat: Vereinsnamen werden umgebrochen, die Zeilen wachsen mit (nie abkuerzen)
local function tableTall(ctx, lg, d, top, font)
  if noTableNotice(lg) then return end
  local lh = font == "small" and 18 or 22
  local y = top + 2
  local cx = draw.width // 2
  local bottom = draw.height - 14
  local c = tableCols(d, font)
  headerRow(c, y + 12)
  y = y + 20
  local labelH = 20
  local nameX = 56 + 34 + 8
  local avail = c.nameRight - nameX
  local function rowInfo(r)
    local lines = wrapLines(r.name, avail, font, 12)
    if #lines == 0 then lines = { "" } end
    return lines, math.max(lh + 8, #lines * lh + 8)
  end
  local room = bottom - y - 3 * labelH - 20
  local maxRows = math.max(1, room // (lh + 8))
  local start = windowStart(d, maxRows)
  local shown, used = 0, 0
  while start + shown < #d.tab do
    local _, h = rowInfo(d.tab[start + shown + 1])
    if used + h > room and shown > 0 then break end
    used = used + h
    shown = shown + 1
  end
  for i, r in ipairs(d.tab) do
    if r.id == d.own.id and i > start + shown then start = math.max(0, math.min(i - shown, #d.tab - shown)) end
  end
  local prev, yy = -1, y
  for i = 1, shown do
    local r = d.tab[start + i]
    local lines, h = rowInfo(r)
    local z = zoneOf(lg, #d.tab, r.pos)
    if z ~= prev and z ~= 0 then
      draw.text(24, yy + 13, zoneLabel(lg, z), "small", zoneColor(z), "left")
      yy = yy + labelH
    end
    prev = z
    local base = yy + lh + 2
    if r.id == d.own.id then mark(14, yy, draw.width - 28, h, 6) end
    draw.text(46, base, r.pos .. ".", font, color.BLACK, "right")
    badge(52, yy + 5, 34, 20, r.tla, r.col, 7)
    for li, l in ipairs(lines) do draw.text(nameX, base + (li - 1) * lh, l, font, color.BLACK, "left") end
    rowNumbers(r, c, base, font)
    yy = yy + h
  end
  windowHint(d, cx, yy + 14, start, shown)
end

local function tableBento(ctx, lg, d, top)
  if draw.height > draw.width then return tableTall(ctx, lg, d, top, "normal") end
  if noTableNotice(lg) then return end
  local y = top + 2
  local cx = draw.width // 2
  local bottom = draw.height - 14
  local c = tableCols(d, "normal")
  headerRow(c, y + 12)
  y = y + 20
  local rowH, labelH = 26, 20
  local maxRows = math.max(1, (bottom - y - 3 * labelH) // rowH)
  local start = windowStart(d, maxRows)
  local shown = math.min(#d.tab - start, maxRows)
  local prev, yy = -1, y
  for i = 1, shown do
    local r = d.tab[start + i]
    local z = zoneOf(lg, #d.tab, r.pos)
    if z ~= prev and z ~= 0 then
      draw.text(24, yy + 13, zoneLabel(lg, z), "small", zoneColor(z), "left")
      yy = yy + labelH
    end
    prev = z
    local base = yy + rowH // 2 + 6
    if r.id == d.own.id then mark(16, yy, draw.width - 32, rowH, 8) end
    draw.text(52, base, r.pos .. ".", "normal", color.BLACK, "right")
    badge(60, base - 16, 36, 20, r.tla, r.col, 7)
    local nameX = 60 + 36 + 10
    draw.text(nameX, base, fit(r.name, c.nameRight - nameX, "normal"), "normal", color.BLACK, "left")
    rowNumbers(r, c, base, "normal")
    yy = yy + rowH
  end
  windowHint(d, cx, yy + 12, start, shown)
end

local function tableSlate(ctx, lg, d, top)
  if draw.height > draw.width then return tableTall(ctx, lg, d, top, "normal") end
  if noTableNotice(lg) then return end
  local y = top + 4
  local cx = draw.width // 2
  local bottom = draw.height - 12
  local c = tableCols(d, "normal")
  headerRow(c, y + 12)
  y = y + 18
  local availH = bottom - y - 20
  local maxRows = math.max(1, availH // 20)
  local start = windowStart(d, maxRows)
  local shown = math.min(#d.tab - start, maxRows)
  local rowH = math.min(availH // math.max(shown, 1), 26)
  for i = 1, shown do
    local r = d.tab[start + i]
    local rowY = y + (i - 1) * rowH
    local base = rowY + rowH // 2 + 6
    local z = zoneOf(lg, #d.tab, r.pos)
    if z ~= 0 then draw.rect(16, rowY + 3, 5, rowH - 6, zoneColor(z), true, 2) end
    if r.id == d.own.id then mark(26, rowY, draw.width - 42, rowH, 6) end
    draw.text(58, base, r.pos .. ".", "normal", color.BLACK, "right")
    badge(66, base - 15, 34, 19, r.tla, r.col, 7)
    local nameX = 66 + 34 + 10
    draw.text(nameX, base, fit(r.name, c.nameRight - nameX, "normal"), "normal", color.BLACK, "left")
    rowNumbers(r, c, base, "normal")
  end
  local legendY = y + shown * rowH + 12
  local lx = 24
  for z = 1, 3 do
    local label = zoneLabel(lg, z)
    if label ~= "" then
      draw.circle(lx + 5, legendY - 4, 5, zoneColor(z), true)
      draw.text(lx + 15, legendY, label, "small", color.BLACK, "left")
      lx = lx + 15 + draw.measure(label, "small") + 24
    end
  end
  windowHint(d, cx, legendY, start, shown)
end

local function tableNano(ctx, lg, d, top)
  if draw.height > draw.width then return tableTall(ctx, lg, d, top, "small") end
  if noTableNotice(lg) then return end
  local y = top + 2
  local cx = draw.width // 2
  local bottom = draw.height - 10
  local c = tableCols(d, "small")
  headerRow(c, y + 11)
  y = y + 16
  local availH = bottom - y
  local maxRows = math.max(1, availH // 16)
  local start = windowStart(d, maxRows)
  local shown = math.min(#d.tab - start, maxRows)
  local rowH = math.min(availH // math.max(shown, 1), 24)
  for i = 1, shown do
    local r = d.tab[start + i]
    local rowY = y + (i - 1) * rowH
    local base = rowY + rowH // 2 + 5
    if r.id == d.own.id then mark(14, rowY, draw.width - 28, rowH, 5) end
    draw.text(40, base, tostring(r.pos), "small", color.BLACK, "right")
    local chipH = math.max(12, math.min(rowH - 3, 18))
    badge(48, rowY + (rowH - chipH) // 2, 34, chipH, r.tla, r.col, 7)
    local nameX = 48 + 34 + 8
    draw.text(nameX, base, fit(r.name, c.nameRight - nameX, "small"), "small", color.BLACK, "left")
    rowNumbers(r, c, base, "small")
    if i < shown then hline(20, rowY + rowH - 1, draw.width - 40) end
  end
  windowHint(d, cx, y + shown * rowH + 10, start, shown)
end

function on_draw(ctx, page)
  EN = ctx.lang == "en"
  SHOW = ctx.cfg.details ~= false or ctx.preview == true
  D, OFF_NOW = nil, nil
  draw.clear(color.WHITE)
  local p = page or 1
  if tonumber(ctx.cfg.page) then p = tonumber(ctx.cfg.page) + 1 end
  local code, lg = cfgOf(ctx)
  if emptyState(ctx, lg) then return end
  local d = readData(ctx)
  local style = setStyle(ctx.cfg.style)
  local top = draw.top
  if p == 2 then
    if style == "flat" then tableSlate(ctx, lg, d, top) elseif style == "compact" then tableNano(ctx, lg, d, top) else tableBento(ctx, lg, d, top) end
  else
    if style == "flat" then teamSlate(ctx, lg, d, top) elseif style == "compact" then teamNano(ctx, lg, d, top) else teamBento(ctx, lg, d, top) end
  end
end

-- Dashboard-Widget: Wappen gegen Wappen, Termin bzw. Live-Stand, optional Tabellenplatz
-- Runde/Spieltag fuers Widget: "MD5" -> Spieltag 5, football-data.org-Stufen uebersetzt, OpenLigaDB liefert den Text schon
local STAGES = { LAST_16 = { "Achtelfinale", "Round of 16" }, QUARTER_FINALS = { "Viertelfinale", "Quarter-final" },
  SEMI_FINALS = { "Halbfinale", "Semi-final" }, FINAL = { "Finale", "Final" }, PLAYOFFS = { "Play-offs", "Play-offs" },
  GROUP_STAGE = { "Gruppenphase", "Group stage" }, LAST_32 = { "Sechzehntelfinale", "Round of 32" },
  LAST_64 = { "1. Runde", "Round 1" }, ROUND_OF_16 = { "Achtelfinale", "Round of 16" } }
local function stageText(cs)
  cs = tostring(cs or "")
  local md = cs:match("^MD(%d+)$")
  if md then return T("Spieltag " .. md, "Matchday " .. md) end
  local st = STAGES[cs]
  if st then return T(st[1], st[2]) end
  return clean((cs:gsub("_", " ")), 28)
end

local function sampleData()
  local t = time.now() or 1790000000
  return { own = { name = "FC Bayern München", tla = "FCB", col = color.RED, pos = 2, pts = 13, id = 0, venue = "" }, tab = {}, last = {},
    nxt = { { when = t + 3 * 86400 + 4 * 3600, home = true, opp = "Borussia Dortmund", tla = "BVB", col = color.YELLOW,
      gf = 0, ga = 0, res = "", live = false, inLg = true } },
    wnext = { when = t + 2 * 86400 + 4 * 3600, home = false, opp = "FC Arsenal", tla = "ARS", col = color.RED,
      gf = 0, ga = 0, res = "", live = false, cn = "Champions League", cs = "MD5", cp = 9, cpt = 10, inLg = false } }
end

function on_widget(ctx, box)
  setStyle(ctx.cfg.style)
  box = widgetFrame(box)
  EN = ctx.lang == "en"
  D, OFF_NOW = nil, nil
  local d = readData(ctx)
  if not d and ctx.sample then d = sampleData() end
  local allComps = ctx.cfg.wAllComps == true -- sonst nur das naechste Spiel der gewaehlten Liga
  local m = d and (allComps and (d.wnext or d.nxt[1]) or d.nxt[1])
  if not m then
    draw.text(box.x + 12, box.y + 16, d and T("Kein Spiel angesetzt", "No match scheduled") or T("Noch keine Daten", "No data yet"), "small", color.BLACK, "left")
    return
  end
  local compact = ctx.cfg.wCompact == true
  local withHA = ctx.cfg.wHomeAway == true
  local withPos = ctx.cfg.wTablePos == true
  local top = box.y
  local maxY = box.y + box.h - 4
  local areaH = maxY - top
  local cx = box.x + box.w // 2
  local crestH = compact and 22 or (areaH >= 110 and 40 or (areaH >= 80 and 32 or 24))
  local crestW = crestH * 3 // 2
  local vsGap = compact and 18 or 22
  local crestY = top + 4
  local leftX = cx - crestW - vsGap // 2
  local rightX = cx + vsGap // 2
  local cf = compact and 7 or 9
  local own = d.own
  local lt, lc, rt, rc = own.tla, own.col, m.tla, m.col
  if not m.home then lt, lc, rt, rc = rt, rc, lt, lc end
  -- Widget-Wappen wie in der eingebauten App - passend skaliert. Erst das kleine Widget-Bild, sonst das grosse der
  -- App-Ansicht (gleicher Verein), sonst die Kuerzel-Kachel.
  local function wbadge(x, tla, col, slot, name)
    if ctx.cfg.crests ~= false then
      local key = nk(name)
      local big = slot == "wown" and "own" or "opp"
      for _, c in ipairs({ { slot, key .. 60 }, { big, key .. 203 }, { "owns", key .. 44 } }) do
        if ctx.data.get("im_" .. c[1]) == c[2] then
          local iw, ih = draw.image_size(c[1])
          if iw and iw > 0 and ih > 0 then
            local dw, dh = crestW, crestW * ih // iw
            if dh > crestH then dh, dw = crestH, crestH * iw // ih end
            if dw > iw then dw, dh = iw, ih end
            draw.image(c[1], x + (crestW - dw) // 2, crestY + (crestH - dh) // 2, dw, dh)
            return
          end
        end
      end
    end
    badge(x, crestY, crestW, crestH, tla, col, cf)
  end
  local ln, rn, ls, rs = cname(own.full, own.name), cname(m.oppFull, m.opp), "wown", "wopp"
  if not m.home then ln, rn, ls, rs = rn, ln, rs, ls end
  wbadge(leftX, lt, lc, ls, ln)
  wbadge(rightX, rt, rc, rs, rn)
  draw.text(cx, crestY + crestH // 2 + 4, "vs", "small", color.BLACK, "center")
  local lineY = crestY + crestH + (compact and 16 or 22)
  if lineY > maxY then return end
  local font = "normal"
  if (box.font or 0) < 0 then font = "small" elseif (box.font or 0) > 0 then font = "medium" end
  if m.live then
    local hg, ag = m.home and m.gf or m.ga, m.home and m.ga or m.gf
    local s = string.format("LIVE  %d:%d", hg, ag)
    local w = draw.measure(s, font)
    local tx = cx + 6
    draw.circle(tx - w // 2 - 8, lineY - 5, 4, color.RED, true)
    draw.text(tx, lineY, s, font, color.RED, "center")
  else
    local p = localParts(m.when)
    local ds = fmtDate(m.when)
    local s = ds .. string.format(" %02d:%02d", p.hour, p.min)
    if withHA then s = (m.home and T("Heim", "Home") or T("Auswärts", "Away")) .. " · " .. s end
    draw.text(cx, lineY, fit(s, box.w - 16, font), font, color.ACCENT_TEXT, "center")
  end
  local otherComp = allComps and m.inLg == false
  local nextY = lineY + (compact and 14 or 17)
  if otherComp and m.cn ~= "" then
    -- anderer Wettbewerb: Name und Runde/Spieltag des angezeigten Spiels
    local lab = m.cn
    local st = stageText(m.cs)
    if st ~= "" then lab = lab .. " · " .. st end
    if nextY <= maxY then
      draw.text(cx, nextY, fit(lab, box.w - 16, "small"), "small", color.BLACK, "center")
      nextY = nextY + (compact and 14 or 17)
    end
  end
  if withPos then
    local pos, pts = own.pos, own.pts
    if otherComp then pos, pts = m.cp, m.cpt end -- Platz und Punkte im Wettbewerb dieses Spiels (ohne Tabelle: nichts)
    if pos > 0 and nextY <= maxY then
      draw.text(cx, nextY, string.format(T("Platz %d · %d Pkt.", "Rank %d · %d pts"), pos, pts), "small", color.BLACK, "center")
    end
  end
end

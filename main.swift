import AppKit
import IOKit.pwr_mgt

struct Tab { let win: Int, idx: Int, cur: Bool, mini: Bool, url: String, title: String }
let args = CommandLine.arguments
let inApp = Bundle.main.bundlePath.hasSuffix(".app")
// Приложение хранит заглушку, шрифты и списки в ~/Library/Application Support/Siesta,
// терминальная версия — рядом с собой
let base: URL = {
  guard inApp else { return URL(fileURLWithPath: args[0]).standardizedFileURL.resolvingSymlinksInPath().deletingLastPathComponent() }
  let fm = FileManager.default
  let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Siesta")
  try? fm.createDirectory(at: dir.appendingPathComponent("fonts"), withIntermediateDirectories: true)
  guard let res = Bundle.main.resourceURL else { return dir }
  func copy(_ name: String, replace: Bool) {
    let from = res.appendingPathComponent(name), to = dir.appendingPathComponent(name)
    guard fm.fileExists(atPath: from.path) else { return }
    if fm.fileExists(atPath: to.path) { guard replace else { return }; try? fm.removeItem(at: to) }
    try? fm.copyItem(at: from, to: to)
  }
  copy("sleep.html", replace: true)
  for f in (try? fm.contentsOfDirectory(atPath: res.appendingPathComponent("fonts").path)) ?? [] { copy("fonts/" + f, replace: true) }
  for f in ["whitelist.txt", "apps-whitelist.txt", "agents.txt"] { copy(f, replace: false) } // ваши правки не затираются
  return dir
}()
let stub = base.appendingPathComponent("sleep.html").absoluteString
func value(_ k: String) -> String? { args.firstIndex(of: k).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
var limit = (Double(value("--minutes") ?? "") ?? 10) * 60
let only = value("--only")

var last: [String: Date] = [:]
func quote(_ s: String) -> String {
  "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
}
func script(_ s: String) -> NSAppleEventDescriptor? {
  var e: NSDictionary?
  let r = NSAppleScript(source: s)?.executeAndReturnError(&e)
  if let e = e { print("Safari:", e[NSAppleScript.errorMessage] ?? e); return nil }
  return r
}
func tabs() -> [Tab]? {
  guard let r = script("""
  set out to {}
  with timeout of 5 seconds
  tell application "Safari"
    repeat with w in (every window whose visible is true or miniaturized is true)
      try
        set end of out to {id of w, index of current tab of w, miniaturized of w, URL of every tab of w, name of every tab of w}
      end try
    end repeat
  end tell
  end timeout
  return out
  """) else { return nil }
  var out: [Tab] = []
  for i in 0..<r.numberOfItems {
    guard let w = r.atIndex(i + 1), let us = w.atIndex(4), let ns = w.atIndex(5) else { continue }
    for j in 0..<us.numberOfItems {
      guard let u = us.atIndex(j + 1)?.stringValue else { continue }
      out.append(Tab(win: Int(w.atIndex(1)!.int32Value), idx: j + 1, cur: Int(w.atIndex(2)!.int32Value) == j + 1,
                     mini: w.atIndex(3)!.booleanValue, url: u, title: ns.atIndex(j + 1)?.stringValue ?? ""))
    }
  }
  return out
}
func setURL(_ t: Tab, _ u: String) -> Bool {
  // Повторная проверка адреса: вкладку могли переместить между опросом и подменой
  script("""
  tell application "Safari"
    if URL of tab \(t.idx) of window id \(t.win) is not \(quote(t.url)) then return false
    set URL of tab \(t.idx) of window id \(t.win) to \(quote(u))
    return true
  end tell
  """)?.booleanValue ?? false
}

func uncovered(_ r: CGRect, _ above: [CGRect]) -> Bool {
  for x in 0..<20 { for y in 0..<20 {
    let p = CGPoint(x: r.minX + r.width * (CGFloat(x) + 0.5) / 20, y: r.minY + r.height * (CGFloat(y) + 0.5) / 20)
    if !above.contains(where: { $0.contains(p) }) { return true }
  } }
  return false
}
func windowVisible() -> (Int) -> Bool {
  func list(_ o: CGWindowListOption) -> [[String: Any]] { CGWindowListCopyWindowInfo(o, kCGNullWindowID) as? [[String: Any]] ?? [] }
  let known = Set(list([.optionAll]).compactMap { $0[kCGWindowNumber as String] as? Int })
  var seen: [Int: Bool] = [:], above: [CGRect] = []
  for w in list([.optionOnScreenOnly, .excludeDesktopElements]) {
    guard let n = w[kCGWindowNumber as String] as? Int, let b = w[kCGWindowBounds as String] as? NSDictionary,
          let r = CGRect(dictionaryRepresentation: b) else { continue }
    seen[n] = uncovered(r, above)
    if (w[kCGWindowLayer as String] as? Int) == 0, (w[kCGWindowAlpha as String] as? Double ?? 0) >= 1 { above.append(r) }
  }
  return { !known.contains($0) || seen[$0] == true } // неизвестное окно считаем видимым
}
func mediaPlaying() -> Bool {
  var d: Unmanaged<CFDictionary>?
  guard IOPMCopyAssertionsByProcess(&d) == kIOReturnSuccess, let x = d?.takeRetainedValue() as? [NSNumber: [[String: Any]]] else { return false }
  return x.values.joined().contains { ($0["AssertName"] as? String ?? "").contains("WebKit Media Playback") }
}

func whitelist() -> [String] {
  ((try? String(contentsOf: base.appendingPathComponent("whitelist.txt"), encoding: .utf8)) ?? "")
    .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
}
// Пока в Safari играет звук, эти сайты (и поддомены) не усыпляются: музыка и видео не прервутся
let mediaSites = ["youtube.com", "youtu.be", "spotify.com", "music.apple.com", "soundcloud.com", "music.yandex.ru", "music.yandex.com",
  "vk.com", "vk.ru", "vkvideo.ru", "rutube.ru", "twitch.tv", "netflix.com", "kinopoisk.ru", "ivi.ru", "okko.tv", "vimeo.com",
  "deezer.com", "tidal.com", "bandcamp.com", "mixcloud.com", "primevideo.com", "disneyplus.com", "hbomax.com", "max.com",
  "tv.apple.com", "dailymotion.com", "kick.com", "zvuk.com", "podcasts.apple.com", "castbox.fm", "radio.garden"]
// Белый список с учётом звука
func sleepWhitelist(media: Bool) -> [String] { whitelist() + (media ? mediaSites : []) }
func matches(_ h: String, _ d: String) -> Bool { h == d || h.hasSuffix("." + d) }
func eligible(_ u: String, _ wl: [String]) -> Bool {
  guard let c = URL(string: u), ["http", "https"].contains(c.scheme ?? ""), let h = c.host?.lowercased() else { return false }
  return !wl.contains { matches(h, $0) } && (only == nil || matches(h, only!))
}
var autoWake = false
func stubURL(_ u: String, _ t: String, since: Date = Date(), extra: String = "") -> String {
  let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
  func e(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: ok) ?? "" }
  return stub + "#u=" + e(u) + "&t=" + e(String(t.prefix(100))) + "&s=\(Int(since.timeIntervalSince1970))" + (autoWake ? "&a=1" : "") + extra
}
func original(_ u: String) -> String? {
  // Узнаём и заглушки из прежнего расположения
  guard u.hasPrefix("file://"), let h = u.range(of: "/sleep.html#") else { return nil }
  for p in u[h.upperBound...].split(separator: "&") where p.hasPrefix("u=") {
    if let o = String(p.dropFirst(2)).removingPercentEncoding, o.hasPrefix("http://") || o.hasPrefix("https://") { return o }
  }
  return nil
}
// Ключ таймера: окно и адрес. Одинаковые адреса в окне делят таймер
func key(_ win: Int, _ url: String) -> String { "\(win)|\(url)" }
func shownKeys(_ ts: [Tab], _ vis: (Int) -> Bool) -> [String] {
  ts.filter { $0.cur && !$0.mini && vis($0.win) }.map { key($0.win, $0.url) }
}
// Отметить вкладки, которые сейчас на экране: их таймер начинается заново
func markShown(_ keys: [String], _ now: Date = Date()) { for k in keys { last[k] = now } }

// Лёгкий опрос: только текущие вкладки видимых окон
func currentTabs() -> [Tab]? {
  guard let r = script("""
  set out to {}
  with timeout of 3 seconds
  tell application "Safari"
    repeat with w in (every window whose visible is true)
      try
        set end of out to {id of w, miniaturized of w, URL of current tab of w}
      end try
    end repeat
  end tell
  end timeout
  return out
  """) else { return nil }
  var out: [Tab] = []
  for i in 0..<r.numberOfItems {
    guard let w = r.atIndex(i + 1), let u = w.atIndex(3)?.stringValue else { continue }
    out.append(Tab(win: Int(w.atIndex(1)!.int32Value), idx: 0, cur: true, mini: w.atIndex(2)!.booleanValue, url: u, title: ""))
  }
  return out
}

func due(_ ts: [Tab], _ now: Date, _ wl: [String], _ vis: (Int) -> Bool) -> [Tab] {
  var next: [String: Date] = [:], out: [Tab] = []
  let shown = Set(shownKeys(ts, vis))
  for t in ts where eligible(t.url, wl) {
    let k = key(t.win, t.url)
    next[k] = shown.contains(k) ? now : (last[k] ?? now)
    if now.timeIntervalSince(next[k]!) >= limit { out.append(t) }
  }
  last = next
  return out
}

func selftest() {
  func check(_ n: String, _ b: Bool) { print(b ? "OK  " : "FAIL", n); if !b { exit(1) } }
  let u = "https://x.com/a?q=\"1\"&b=2#%D1%8F"
  check("адрес восстанавливается без потерь", original(stubURL(u, "Тест & \"x\"")) == u && original(stubURL(u, "", extra: "&m=30&c=1.5")) == u)
  let w = webStats(); check("замер веб-процессов", w.mem > 0 && w.cpu > 0)
  check("старая заглушка узнаётся", original("file:///old/place/SafariSleep/sleep.html#u=https%3A%2F%2Fa.com%2F&t=A") == "https://a.com/")
  check("javascript: отклоняется", original(stub + "#u=javascript%3Aalert(1)") == nil)
  check("белый список с поддоменами", !eligible("https://a.figma.com/", ["figma.com"]) && eligible("https://notfigma.com/", ["figma.com"]))
  check("file: не трогаем", !eligible("file:///a", []))
  let a = Tab(win: 1, idx: 1, cur: true, mini: false, url: "https://a.com/", title: ""), b = Tab(win: 1, idx: 2, cur: false, mini: false, url: "https://b.com/", title: "")
  let t0 = Date()
  check("сразу ничего не усыпляется", due([a, b], t0, [], { _ in true }).isEmpty)
  check("фоновая засыпает, видимая нет", due([a, b], t0 + limit, [], { _ in true }).map(\.idx) == [2])
  check("скрытое окно: засыпает после таймера", due([a], t0 + limit * 1.5, [], { _ in false }).isEmpty && due([a], t0 + limit * 2, [], { _ in false }).map(\.idx) == [1])
  // Вкладку открыли между полными проверками (или пока играло медиа): отсчёт идёт от этого просмотра
  last = [:]
  _ = due([a, b], t0, [], { _ in true })
  markShown([key(b.win, b.url)], t0 + limit * 0.9)
  check("короткий просмотр продлевает сон", due([a, b], t0 + limit, [], { _ in true }).isEmpty
    && due([a, b], t0 + limit * 1.9, [], { _ in true }).map(\.idx) == [2])
  check("видимые вкладки по лёгкому опросу", shownKeys([a, b, Tab(win: 2, idx: 1, cur: true, mini: true, url: "https://c.com/", title: "")], { _ in true }) == [key(1, "https://a.com/")])
  last = [:]
  let ag = ["claude", "codex", "hermes", "opencode"]
  last = [:]
  let yt = Tab(win: 3, idx: 1, cur: false, mini: false, url: "https://www.youtube.com/watch?v=1", title: ""),
      el = Tab(win: 3, idx: 2, cur: false, mini: false, url: "https://elevenlabs.io/", title: "")
  _ = due([yt, el], t0, mediaSites, { _ in true })
  check("при звуке фоновая засыпает, видео нет", due([yt, el], t0 + limit, mediaSites, { _ in true }).map(\.idx) == [2])
  check("агенты узнаются", agentMatch(["/opt/homebrew/bin/codex"], ag) == "codex" && agentMatch(["/usr/bin/python3", "python3", "/Users/a/hermes/run.py"], ag) == "hermes"
    && agentMatch(["/Applications/Claude.app/Contents/MacOS/Claude"], ag) == "claude" && agentMatch(["/usr/bin/node", "node", "/x/opencode-ai/bin/opencode"], ag) == "opencode"
    && agentMatch(["/usr/bin/vim", "vim", "notes-about-claudette.txt"], ag) == nil && agentMatch(["/bin/zsh", "-zsh"], ag) == nil)
  check("процесс относится к программе-предку", owner(30, [30: 20, 20: 10, 10: 1], [10]) == 10 && owner(30, [30: 1], [10]) == nil)
  let r = CGRect(x: 0, y: 0, width: 100, height: 100)
  check("перекрытие окон", uncovered(r, []) && !uncovered(r, [r]) && uncovered(r, [CGRect(x: 0, y: 0, width: 50, height: 100)]))
}

// Сумма по всем веб-процессам WebKit: память (МБ) и накопленное время CPU (с)
// Сумма по всем веб-процессам WebKit: память (МБ) и накопленное время CPU (с)
func webStats() -> (mem: Double, cpu: Double) {
  var mem = 0.0, cpu = 0.0
  var path = [CChar](repeating: 0, count: 4096)
  for p in allPids() {
    guard proc_pidpath(p, &path, UInt32(path.count)) > 0, String(cString: path).contains("WebKit.WebContent"), let u = usage(p) else { continue }
    mem += u.mem; cpu += u.cpu
  }
  return (mem, cpu)
}
func safariRunning() -> Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").isEmpty }
setvbuf(stdout, nil, _IOLBF, 0)
if args.contains("--selftest") { selftest() }
else if let p = value("--preview") { preview(p) }
else if let d = value("--iconset") {
  for px in [16, 32, 64, 128, 256, 512, 1024] {
    if px <= 512 { renderPNG(px, d + "/icon_\(px)x\(px).png", drawAppIcon) }
    if px >= 32 { renderPNG(px, d + "/icon_\(px / 2)x\(px / 2)@2x.png", drawAppIcon) }
  }
}
else if let d = value("--icons") {
  renderPNG(1024, d + "/app-1024.png", drawAppIcon)
  renderPNG(256, d + "/glyph-256.png", drawMenuGlyph)
  renderPNG(38, d + "/glyph-38.png", drawMenuGlyph)
}
else if args.contains("--apps") {
  let w = AppWatch(); w.minIdle = 0; w.minCPU = 0
  _ = w.sample(); sleep(5)
  for r in w.sample().sorted(by: { $0.cpu > $1.cpu }).prefix(8) { print(String(format: "%-24@ %5.1f%% CPU %6.0f MB", r.app.localizedName ?? "?", r.cpu, r.mem)) }
  print("агенты за 5 с с заметной нагрузкой:", w.agents.working, "| сон запрещён:", w.agents.assertion != 0)
  print("всего найдено процессов агентов:", w.agents.match.values.filter { $0.name != nil }.count)
}
else if args.contains("--diagnose") {
  // Только чтение: почему вкладка спит или не спит
  let media = mediaPlaying()
  print("звук в Safari:", media ? "играет (музыкальные и видеосайты не трогаю)" : "нет")
  if safariRunning(), let ts = tabs() {
    let vis = windowVisible(), wl = sleepWhitelist(media: media), shown = Set(shownKeys(ts, vis))
    for t in ts {
      let host = URL(string: t.url)?.host ?? (original(t.url) != nil ? "заглушка" : String(t.url.prefix(12)))
      let why = original(t.url) != nil ? "спит"
        : !eligible(t.url, wl) ? (!t.url.hasPrefix("http") ? "не сайт" : eligible(t.url, whitelist()) ? "играет звук, сайт с музыкой/видео" : "в белом списке")
        : shown.contains(key(t.win, t.url)) ? "на экране" : t.cur ? "текущая, окно скрыто" : "может уснуть"
      print("окно \(t.win) вкладка \(t.idx)\(t.cur ? "*" : " ")  \(host)  — \(why)")
    }
  }
}
else if args.contains("--stats") { for _ in 0..<2 { let a = webStats(); print(String(format: "web: %.0f MB, cpu %.1f s", a.mem, a.cpu)); sleep(2) } }
else if inApp {
  let ui = UI()
  NSApplication.shared.setActivationPolicy(.accessory)
  NSApplication.shared.delegate = ui
  withExtendedLifetime(ui) { NSApplication.shared.run() }
}
else if args.contains("--restore") {
  if safariRunning(), let ts = tabs() {
    var n = 0
    for t in ts { if let o = original(t.url), setURL(t, o) { n += 1 } }
    print("Восстановлено вкладок:", n)
  }
} else {
  let run = args.contains("--run")
  print(run ? "Работаю: простой \(Int(limit / 60)) мин. Остановить: Ctrl+C" : "Пробный режим: ничего не меняю")
  while true {
    if safariRunning(), let ts = tabs() {
      let d = due(ts, Date(), sleepWhitelist(media: mediaPlaying()), windowVisible())
      if !run { print("Вкладок: \(ts.count), можно усыплять: \(ts.filter { eligible($0.url, whitelist()) }.count)"); break }
      for t in d where setURL(t, stubURL(t.url, t.title)) { print("Усыплено:", URL(string: t.url)?.host ?? "?") }
    } else if !run { print("Safari не запущен или недоступен"); break }
    RunLoop.current.run(until: Date() + 30)
  }
}

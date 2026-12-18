import AppKit

final class BarView: NSView {
  var parts: [(String, Int, NSColor)] = []
  override func draw(_ r: NSRect) {
    let total = max(1, parts.reduce(0) { $0 + $1.1 })
    let box = NSRect(x: 14, y: 72, width: bounds.width - 28, height: 14)
    NSGraphicsContext.saveGraphicsState()
    NSBezierPath(roundedRect: box, xRadius: 7, yRadius: 7).addClip()
    NSColor.quaternaryLabelColor.setFill(); box.fill()
    var x = box.minX
    for p in parts {
      let w = box.width * CGFloat(p.1) / CGFloat(total)
      p.2.setFill(); NSRect(x: x, y: box.minY, width: w, height: box.height).fill(); x += w
    }
    NSGraphicsContext.restoreGraphicsState()
    for (i, p) in parts.enumerated() {
      let y = CGFloat(48 - i * 20)
      p.2.setFill(); NSBezierPath(ovalIn: NSRect(x: 16, y: y + 4, width: 9, height: 9)).fill()
      ("\(p.0): \(p.1)" as NSString).draw(at: NSPoint(x: 32, y: y), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.labelColor])
    }
  }
}

final class UI: NSObject, NSApplicationDelegate {
  let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
  let bar = BarView(frame: NSRect(x: 0, y: 0, width: 290, height: 96))
  let menu = NSMenu()
  let status = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  let toggle = NSMenuItem(title: "Усыплять автоматически", action: #selector(flip), keyEquivalent: "")
  let timers = NSMenu()
  var on = false, note = "Пауза"
  let stats = NSMenuItem(title: "", action: nil, keyEquivalent: "")
  let autoItem = NSMenuItem(title: "Будить сразу при открытии вкладки", action: #selector(flipAuto), keyEquivalent: "")
  var prev: (mem: Double, cpu: Double, at: Date)?
  var rate = 0.0, freedMB = 0.0, freedCPU = 0.0
  // Вкладки, усыплённые в прошлый опрос: ждут замера «после»
  let watch = AppWatch()
  var appRows: [AppRow] = [], lastTabs: [Tab] = [], appNote = ""
  let appsHeader = NSMenuItem(title: "Фоновые программы", action: nil, keyEquivalent: "")
  let agentItem = NSMenuItem(title: "Не давать засыпать, пока работают ИИ-агенты", action: #selector(flipAgents), keyEquivalent: "")
  var pending: (tabs: [(win: Int, idx: Int, url: String, title: String, since: Date)], mem: Double, rate: Double)?

  // Настройки переживают перезапуск. По умолчанию усыпление включено
  let prefs = UserDefaults.standard
  func save() {
    prefs.set(on, forKey: "on"); prefs.set(autoWake, forKey: "autoWake")
    prefs.set(limit, forKey: "limit"); prefs.set(watch.agents.enabled, forKey: "agents")
  }
  func load() {
    on = prefs.object(forKey: "on") as? Bool ?? true
    autoWake = prefs.bool(forKey: "autoWake")
    if !args.contains("--minutes"), let l = prefs.object(forKey: "limit") as? Double, l >= 60 { limit = l }
    watch.agents.enabled = prefs.object(forKey: "agents") as? Bool ?? true
  }

  func applicationDidFinishLaunching(_ n: Notification) {
    load()
    menu.autoenablesItems = false
    status.isEnabled = false
    menu.addItem(status)
    let v = NSMenuItem(); v.view = bar; menu.addItem(v)
    stats.isEnabled = false; menu.addItem(stats)
    menu.addItem(.separator())
    menu.addItem(toggle)
    menu.addItem(autoItem)
    let tm = NSMenuItem(title: "Засыпать через", action: nil, keyEquivalent: "")
    for m in [1, 5, 10, 30, 60] {
      let i = NSMenuItem(title: "\(m) мин", action: #selector(setTime(_:)), keyEquivalent: "")
      i.tag = m; i.target = self; timers.addItem(i)
    }
    tm.submenu = timers; menu.addItem(tm)
    menu.addItem(.separator())
    appsHeader.isEnabled = false
    menu.addItem(appsHeader)
    menu.addItem(.separator())
    menu.addItem(agentItem)
    menu.addItem(.separator())
    for (t, s) in [("Разбудить все", #selector(wake)), ("Обновить", #selector(refresh)), ("Белый список сайтов…", #selector(openList)), ("Белый список программ…", #selector(openAppList)), ("Список ИИ-агентов…", #selector(openAgents))] {
      menu.addItem(NSMenuItem(title: t, action: s, keyEquivalent: ""))
    }
    menu.addItem(.separator())
    menu.addItem(NSMenuItem(title: "Разбудить все и выйти", action: #selector(quit), keyEquivalent: "q"))
    for i in menu.items where i.action != nil { i.target = self }
    item.menu = menu
    show([])
    if !args.contains("--no-poll") {
      DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.tick() }
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.reveal() }
    }
    if args.contains("--no-poll") { // диагностика без обращения к Safari
      DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
        print("menu:", self.menu.items.map(\.title), "visible:", self.item.isVisible, "frame:", self.item.button?.window?.frame ?? .zero, "image:", self.item.button?.image != nil)
      }
    }
    appRows = watch.sample()
    let t = Timer(timeInterval: 30, repeats: true) { _ in
      self.appRows = self.watch.sample()
      if self.on { self.tick() } else { self.show(self.lastTabs) }
    }
    t.tolerance = 5
    RunLoop.main.add(t, forMode: .common)
    // Каждые 5 с отмечаем, какие вкладки сейчас на экране: короткий просмотр тоже продлевает сон
    let fast = Timer(timeInterval: 5, repeats: true) { _ in self.glance() }
    fast.tolerance = 1
    RunLoop.main.add(fast, forMode: .common)
  }

  func glance() {
    guard on, safariRunning(), let cur = currentTabs() else { return }
    markShown(shownKeys(cur, windowVisible()))
  }

  // Открыть меню под значком: видно, где программа, сразу после запуска
  func reveal() { item.button?.performClick(nil) }
  func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows f: Bool) -> Bool { reveal(); return false }

  func show(_ ts: [Tab]) {
    lastTabs = ts
    showApps()
    let wl = whitelist()
    let asleep = ts.filter { original($0.url) != nil }.count
    let can = ts.filter { eligible($0.url, wl) }.count
    bar.parts = [("Спят", asleep, .systemIndigo), ("Работают", can, .systemGreen), ("Не усыпляются", ts.count - asleep - can, .systemGray)]
    bar.needsDisplay = true
    status.title = note
    autoItem.state = autoWake ? .on : .off
    var s = String(format: "Веб-процессы: %.0f МБ, %.0f%% CPU", prev?.mem ?? 0, rate)
    if freedMB > 0 || freedCPU > 0 { s += String(format: "\nСон освободил ≈%.0f МБ, ≈%.0f%% CPU", freedMB, freedCPU) }
    stats.title = s
    toggle.state = on ? .on : .off
    for i in timers.items { i.state = Double(i.tag) * 60 == limit ? .on : .off }
    let b = item.button
    b?.image = menuIcon()
    b?.imagePosition = .imageLeading
    b?.title = (asleep > 0 ? " \(asleep)" : "") + (watch.agents.assertion != 0 ? " ☕︎" : "")
  }

  func measure() {
    let now = webStats(), t = Date()
    if let p = prev, t.timeIntervalSince(p.at) > 1 { rate = max(0, (now.cpu - p.cpu) / t.timeIntervalSince(p.at) * 100) }
    prev = (now.mem, now.cpu, t)
  }
  // Сравнивает расход до и после прошлого усыпления и записывает оценку на заглушки
  func settle() {
    guard let p = pending, let cur = prev else { return }
    pending = nil
    let n = Double(p.tabs.count)
    let mb = max(0, (p.mem - cur.mem) / n), cpu = max(0, (p.rate - rate) / n)
    freedMB += mb * n; freedCPU += cpu * n
    for t in p.tabs {
      let old = stubURL(t.url, t.title, since: t.since)
      _ = setURL(Tab(win: t.win, idx: t.idx, cur: false, mini: false, url: old, title: t.title),
                 stubURL(t.url, t.title, since: t.since, extra: String(format: "&m=%.0f&c=%.1f", mb, cpu)))
    }
  }

  func tick() {
    measure()
    guard safariRunning() else { note = "Safari не запущен"; show([]); return }
    guard var ts = tabs() else { note = "Нет доступа к Safari: проверьте «Автоматизация»"; show([]); return }
    if on {
      let media = mediaPlaying()
      note = media ? "Звук в Safari: музыку и видео не трогаю" : "Включено: сон через \(Int(limit / 60)) мин"
      // Во время звука усыпляем фоновые вкладки, кроме музыкальных и видеосайтов
      settle()
      var failed = 0, done: [(win: Int, idx: Int, url: String, title: String, since: Date)] = []
      let memBefore = prev?.mem ?? 0, now = Date()
      for t in due(ts, now, sleepWhitelist(media: media), windowVisible()) {
        if setURL(t, stubURL(t.url, t.title, since: now)) { done.append((t.win, t.idx, t.url, t.title, now)) } else { failed += 1 }
      }
      if !done.isEmpty { pending = (done, memBefore, rate) }
      if failed > 0 { note = "Не удалось усыпить вкладок: \(failed)" }
      ts = tabs() ?? ts
    } else { note = "Пауза" }
    show(ts)
  }
  @objc func flip() { on.toggle(); save(); last = [:]; tick() }
  @objc func setTime(_ s: NSMenuItem) { limit = Double(s.tag) * 60; save(); last = [:]; tick() }
  @objc func refresh() { appRows = watch.sample(); tick() }
  @objc func openAppList() { NSWorkspace.shared.open(base.appendingPathComponent("apps-whitelist.txt")) }

  @objc func flipAgents() { watch.agents.enabled.toggle(); save(); watch.agents.apply(); show(lastTabs) }
  @objc func openAgents() { NSWorkspace.shared.open(base.appendingPathComponent("agents.txt")) }

  // Подпись под пунктом: на macOS 14.4+ — второй строкой, раньше — подсказкой
  func setSubtitle(_ i: NSMenuItem, _ s: String) {
    if #available(macOS 14.4, *) { i.subtitle = s } else { i.toolTip = s }
  }

  func showApps() {
    let g = watch.agents
    agentItem.state = g.enabled ? .on : .off
    setSubtitle(agentItem, !g.enabled ? "Выключено" : g.working.isEmpty ? "Сейчас агенты не работают"
      : "Работают: " + g.working.joined(separator: ", ") + ". Mac и экран не уснут")
    for i in menu.items where i.tag == 777 { menu.removeItem(i) }
    let s = watch.suggestions(appRows)
    var at = menu.index(of: appsHeader) + 1
    func add(_ i: NSMenuItem) { i.tag = 777; menu.insertItem(i, at: at); at += 1 }
    if !appNote.isEmpty { let n = NSMenuItem(title: appNote, action: nil, keyEquivalent: ""); n.isEnabled = false; add(n) }
    if s.isEmpty {
      let n = NSMenuItem(title: "Никто не тратит энергию в фоне", action: nil, keyEquivalent: ""); n.isEnabled = false; add(n)
    }
    for r in s {
      let i = NSMenuItem(title: String(format: "%@  ≈%.0f%% CPU · %.0f МБ", r.app.localizedName ?? "?", max(1, r.cpu.rounded()), r.mem),
                         action: #selector(quitApp(_:)), keyEquivalent: "")
      setSubtitle(i, idleText(r) + " · нажмите, чтобы закрыть")
      i.target = self; i.representedObject = r.app
      if let img = r.app.icon?.copy() as? NSImage { img.size = NSSize(width: 18, height: 18); i.image = img }
      add(i)
    }
    if s.count > 1 { add(NSMenuItem(title: "Закрыть все предложенные", action: #selector(quitAllApps), keyEquivalent: "")); menu.item(at: at - 1)?.target = self }
    let total = appRows.filter { !$0.app.isActive }.reduce(0) { $0 + $1.cpu }
    appsHeader.title = String(format: "Фоновые программы: ≈%.0f%% CPU", total)
  }
  func close(_ apps: [NSRunningApplication]) {
    // Обычный выход: программа сама спросит про несохранённое
    for a in apps { a.terminate() }
    appNote = ""
    DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
      let left = apps.filter { !$0.isTerminated }.compactMap(\.localizedName)
      self.appNote = left.isEmpty ? "" : "Не закрылись: " + left.joined(separator: ", ") + " (возможно, ждут ответа)"
      self.appRows = self.watch.sample().filter { !$0.app.isTerminated }
      self.show(self.lastTabs)
    }
  }
  @objc func quitApp(_ s: NSMenuItem) { if let a = s.representedObject as? NSRunningApplication { close([a]) } }
  @objc func quitAllApps() { close(watch.suggestions(appRows).map(\.app)) }
  @objc func flipAuto() { autoWake.toggle(); save(); show(tabs() ?? []) }
  @objc func openList() { NSWorkspace.shared.open(base.appendingPathComponent("whitelist.txt")) }
  func wakeAll() -> Bool {
    guard safariRunning() else { return true }
    guard let ts = tabs() else { return false }
    return ts.reduce(true) { ok, t in original(t.url).map { setURL(t, $0) && ok } ?? ok }
  }
  @objc func wake() {
    pending = nil
    let ok = wakeAll(); last = [:]; tick()
    if !ok { note = "Не все вкладки удалось разбудить"; status.title = note }
  }
  @objc func quit() {
    if !wakeAll() { note = "Не все вкладки разбужены, выход отменён"; status.title = note; NSSound.beep(); return }
    NSApp.terminate(nil)
  }
}
func preview(_ path: String) {
  let v = BarView(frame: NSRect(x: 0, y: 0, width: 290, height: 96))
  v.parts = [("Спят", 12, .systemIndigo), ("Работают", 5, .systemGreen), ("Не усыпляются", 3, .systemGray)]
  let r = v.bitmapImageRepForCachingDisplay(in: v.bounds)!
  v.cacheDisplay(in: v.bounds, to: r)
  try! r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

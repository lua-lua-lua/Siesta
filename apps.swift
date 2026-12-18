import AppKit

// Фоновые программы: сколько CPU и памяти они тратят вместе с дочерними процессами
// и как давно вы ими пользовались. Ничего не закрывает само.

struct AppRow {
  let app: NSRunningApplication
  let cpu: Double      // средний % CPU за последние ~5 мин
  let mem: Double      // МБ
  let idle: TimeInterval
  let exact: Bool      // false: программа не открывалась с запуска Siesta
}

func usage(_ p: pid_t) -> (mem: Double, cpu: Double)? {
  var ri = rusage_info_v4()
  let ok = withUnsafeMutablePointer(to: &ri) {
    $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(p, RUSAGE_INFO_V4, $0) }
  }
  guard ok == 0 else { return nil }
  return (Double(ri.ri_phys_footprint) / 1_048_576, Double(ri.ri_user_time + ri.ri_system_time) * ticksToSeconds)
}
let ticksToSeconds: Double = { var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb); return Double(tb.numer) / Double(tb.denom) / 1e9 }()

func allPids() -> [pid_t] {
  let n = proc_listallpids(nil, 0)
  var pids = [pid_t](repeating: 0, count: Int(n) + 64)
  let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
  return pids.prefix(Int(max(0, got))).filter { $0 > 0 }
}
func parent(_ p: pid_t) -> pid_t {
  var info = proc_bsdinfo()
  let size = Int32(MemoryLayout<proc_bsdinfo>.size)
  return proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &info, size) == size ? pid_t(info.pbi_ppid) : 0
}
// Чьей программе принадлежит процесс: ближайший предок из списка программ
func owner(_ p: pid_t, _ ppid: [pid_t: pid_t], _ apps: Set<pid_t>) -> pid_t? {
  var cur = p
  for _ in 0..<12 {
    if apps.contains(cur) { return cur }
    guard let up = ppid[cur], up > 1, up != cur else { return nil }
    cur = up
  }
  return nil
}

func appWhitelist() -> Set<String> {
  Set(((try? String(contentsOf: base.appendingPathComponent("apps-whitelist.txt"), encoding: .utf8)) ?? "")
    .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty && !$0.hasPrefix("#") })
}

final class AppWatch {
  var hist: [pid_t: [(at: Date, cpu: Double)]] = [:]
  var lastUsed: [pid_t: Date] = [:]
  let started = Date()
  var minIdle: TimeInterval = 15 * 60, minCPU = 1.0
  var obs: [NSObjectProtocol] = []
  let agents = AgentGuard()

  init() {
    let nc = NSWorkspace.shared.notificationCenter
    for name in [NSWorkspace.didActivateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification] {
      obs.append(nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
        if let a = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication { self?.lastUsed[a.processIdentifier] = Date() }
      })
    }
  }

  // Один замер; вызывать раз в 30 с
  func sample() -> [AppRow] {
    let now = Date()
    let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && !$0.isTerminated }
    let appPids = Set(apps.map(\.processIdentifier))
    let pids = allPids()
    var ppid: [pid_t: pid_t] = [:]
    for p in pids { ppid[p] = parent(p) }
    agents.sample(pids)
    var cpu: [pid_t: Double] = [:], mem: [pid_t: Double] = [:]
    for p in pids {
      guard let o = owner(p, ppid, appPids), let u = usage(p) else { continue }
      cpu[o, default: 0] += u.cpu; mem[o, default: 0] += u.mem
    }
    var rows: [AppRow] = []
    for a in apps {
      let p = a.processIdentifier
      var h = hist[p] ?? []
      h.append((now, cpu[p] ?? 0))
      h = h.filter { now.timeIntervalSince($0.at) <= 330 }
      hist[p] = h
      guard let first = h.first, h.count >= 2, now.timeIntervalSince(first.at) > 1 else { continue }
      let rate = max(0, (h.last!.cpu - first.cpu) / now.timeIntervalSince(first.at) * 100)
      let used = lastUsed[p]
      rows.append(AppRow(app: a, cpu: rate, mem: mem[p] ?? 0, idle: now.timeIntervalSince(used ?? started), exact: used != nil))
    }
    hist = hist.filter { appPids.contains($0.key) }
    return rows
  }

  // Кого предложить закрыть: не на экране, давно не открывались, заметно тратят CPU, не в белом списке
  func suggestions(_ rows: [AppRow]) -> [AppRow] {
    let wl = appWhitelist(), me = ProcessInfo.processInfo.processIdentifier
    return rows.filter { r in
      let id = (r.app.bundleIdentifier ?? "").lowercased(), name = (r.app.localizedName ?? "").lowercased()
      return !r.app.isActive && !(agents.enabled && agents.isAgentApp(r.app)) && r.app.processIdentifier != me && !wl.contains(id) && !wl.contains(name)
        && r.idle >= minIdle && r.cpu >= minCPU
    }.sorted { $0.cpu > $1.cpu }.prefix(6).map { $0 }
  }
}

func idleText(_ r: AppRow) -> String {
  let m = Int(r.idle / 60)
  let t = m >= 60 ? "\(m / 60) ч \(m % 60) мин" : "\(m) мин"
  return r.exact ? "не открывалась \(t)" : "не открывалась больше \(t)"
}

// MARK: ИИ-агенты

func agentNames() -> [String] {
  ((try? String(contentsOf: base.appendingPathComponent("agents.txt"), encoding: .utf8)) ?? "claude\ncodex\nantigravity\nhermes\nopencode")
    .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
}
// Путь программы и первые аргументы: так узнаём и `python hermes`, и `node .../opencode`
func commandLine(_ p: pid_t) -> [String] {
  var mib = [CTL_KERN, KERN_PROCARGS2, p], size = 0
  guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 4 else { return [] }
  var buf = [UInt8](repeating: 0, count: size)
  guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return [] }
  let argc = Int(buf.withUnsafeBytes { $0.load(as: Int32.self) })
  var parts: [String] = [], i = 4, cur: [UInt8] = []
  while i < size && parts.count < argc + 1 {
    if buf[i] == 0 { if !cur.isEmpty { parts.append(String(decoding: cur, as: UTF8.self)); cur = [] } } else { cur.append(buf[i]) }
    i += 1
  }
  return Array(parts.prefix(4)) // путь, argv[0], argv[1], argv[2]
}
// Совпадает ли команда с агентом: имя как отдельная часть пути, программы или скрипта
func agentMatch(_ parts: [String], _ names: [String]) -> String? {
  for part in parts {
    for comp in part.lowercased().split(separator: "/") {
      let stem = comp.split(separator: ".").first.map(String.init) ?? String(comp)
      for n in names where stem == n || stem.hasPrefix(n + " ") || stem.hasPrefix(n + "-") { return n }
    }
  }
  return nil
}

final class AgentGuard {
  var enabled = true
  var hist: [(at: Date, cpu: [String: Double])] = []
  var working: [String] = []
  var assertion: IOPMAssertionID = 0
  var match: [pid_t: (key: String, name: String?)] = [:]
  let threshold = 3.0 // % CPU в среднем за минуту

  func sample(_ pids: [pid_t]) {
    let names = agentNames(), now = Date()
    var cpu: [String: Double] = [:]
    var seen: [pid_t: (key: String, name: String?)] = [:]
    var path = [CChar](repeating: 0, count: 4096)
    for p in pids {
      let key = proc_pidpath(p, &path, UInt32(path.count)) > 0 ? String(cString: path) : ""
      let m: String?
      if let c = match[p], c.key == key { m = c.name } else { m = agentMatch(commandLine(p), names) }
      seen[p] = (key, m)
      if let n = m, let u = usage(p) { cpu[n, default: 0] += u.cpu }
    }
    match = seen
    hist.append((now, cpu))
    hist = hist.filter { now.timeIntervalSince($0.at) <= 75 }
    if let first = hist.first, now.timeIntervalSince(first.at) > 1 {
      let dt = now.timeIntervalSince(first.at)
      working = cpu.compactMap { n, c in (c - (first.cpu[n] ?? c)) / dt * 100 >= threshold ? n : nil }.sorted()
    }
    apply()
  }
  func apply() {
    let want = enabled && !working.isEmpty
    if want && assertion == 0 {
      IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                  "Siesta: работают ИИ-агенты" as CFString, &assertion)
    } else if !want && assertion != 0 {
      IOPMAssertionRelease(assertion); assertion = 0
    }
  }
  func isAgentApp(_ a: NSRunningApplication) -> Bool {
    let names = agentNames()
    return agentMatch([a.bundleURL?.path ?? "", a.localizedName ?? "", a.bundleIdentifier ?? ""], names) != nil
      || names.contains { (a.localizedName ?? "").lowercased() == $0 }
  }
}

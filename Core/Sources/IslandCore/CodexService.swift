import Foundation

struct RunningProcess: Equatable {
    let id: Int32
    let parent: Int32
    let name: String
    let hasTerminal: Bool

    static func all() -> [RunningProcess] {
        var ids = [Int32](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let count = proc_listallpids(&ids, Int32(ids.count * MemoryLayout<Int32>.size))
        return ids.prefix(max(0, Int(count))).compactMap(RunningProcess.init)
    }

    static func name(of process: Int32) -> String? { RunningProcess(process)?.name }

    static func path(of process: Int32) -> String? {
        var path = [UInt8](repeating: 0, count: Int(4 * MAXPATHLEN))
        let count = proc_pidpath(process, &path, UInt32(path.count))
        return count > 0 ? String(decoding: path.prefix(Int(count)), as: UTF8.self) : nil
    }

    /// `nil` for processes of other users.
    static func folder(of process: Int32) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(process, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return path.isEmpty ? nil : path
    }
}

extension RunningProcess {
    private init?(_ id: Int32) {
        // The short form is the one the system also gives out about processes of other users, such as "login".
        var short = proc_bsdshortinfo()
        let shortSize = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        guard proc_pidinfo(id, PROC_PIDT_SHORTBSDINFO, 0, &short, shortSize) == shortSize else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        let isOurs = proc_pidinfo(id, PROC_PIDTBSDINFO, 0, &info, size) == size
        self.init(
            id: id, parent: Int32(bitPattern: short.pbsi_ppid),
            name: withUnsafeBytes(of: short.pbsi_comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) },
            hasTerminal: isOurs && info.e_tdev != UInt32.max
        )
    }
}

extension Origin {
    /// The Codex CLI can leave its work to a service in the background, and then that one runs the hooks. It outlives
    /// every window, and what it has kept of its first start names an app that may have nothing to do with the request.
    ///
    /// - Returns: where the window with Codex is, or nothing at all when that is not certain.
    func pastCodexService(
        folder: String?, processes: @autoclosure () -> [RunningProcess], folderOf: (Int32) -> String?
    ) -> Origin {
        // Under a window the way up ends at an app, under tmux at tmux.
        guard let top = parentPIDs.last else { return self }
        let all = Dictionary(processes().map { ($0.id, $0) }) { first, _ in first }
        guard let service = all[top], service.name == "codex", service.parent <= 1 else { return self }

        let windows = all.values.filter { $0.name == "codex" && $0.hasTerminal && !parentPIDs.contains($0.id) }
        // The window with this task may be closed, so any other folder is another task.
        let ways = windows.filter { folder == nil || folderOf($0.id) == folder }.sorted { $0.id < $1.id }.map { window in
            var way = [window.id]
            while let next = all[way.last!]?.parent, next > 1, way.count < 8 { way.append(next) }
            return way
        }
        guard let way = ways.first, ways.allSatisfy({ $0.last == way.last }) else { return Origin() }
        return Origin(parentPIDs: way)
    }
}

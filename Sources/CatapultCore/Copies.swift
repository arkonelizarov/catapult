import Foundation

/// Only one Catapult runs. Copies in two folders are two apps to macOS, and each would keep its own list of paired Macs.
public enum Copies {
    struct Copy: Equatable {
        let process: pid_t
        /// In microseconds.
        let started: UInt64
    }

    /// The copies among `processes` that this one must quit.
    public static func toQuit(_ processes: [pid_t]) -> [pid_t] {
        guard let own = copy(getpid()) else { return [] }
        return toQuit(processes.compactMap(copy), own: own)
    }

    /// The one that was opened last stays. If two start together, each comes to the same answer.
    static func toQuit(_ others: [Copy], own: Copy) -> [pid_t] {
        others.filter { ($0.started, $0.process) < (own.started, own.process) }.map(\.process)
    }

    /// nil if it has ended or belongs to another user.
    static func copy(_ process: pid_t) -> Copy? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(process, PROC_PIDTBSDINFO, 0, &info, size) == size, info.pbi_uid == getuid() else { return nil }
        return Copy(process: process, started: info.pbi_start_tvsec * 1_000_000 + info.pbi_start_tvusec)
    }
}

import AppKit
import Darwin

/// Standalone AppKit host. Never boots the application, WebKit, engine, or updater.
@main struct LeanShellWindow {
    static func usage() -> (Double, Double, Double) {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        precondition(result == 0)
        // rusage_info CPU fields are Mach absolute ticks, not nanoseconds.
        var cpu = rusage()
        precondition(getrusage(RUSAGE_SELF, &cpu) == 0)
        let cpuSeconds = Double(cpu.ru_utime.tv_sec + cpu.ru_stime.tv_sec)
            + Double(cpu.ru_utime.tv_usec + cpu.ru_stime.tv_usec) / 1_000_000
        return (cpuSeconds,
                Double(usage.ri_phys_footprint) / 1048576,
                Double(usage.ri_lifetime_max_phys_footprint) / 1048576)
    }
    @MainActor static func idle(_ label: String) async {
        let start = ProcessInfo.processInfo.systemUptime, u = usage()
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        let v = usage()
        print(String(format: "%@ 5s cpu %.4f%% physical %.3f MiB peak %.3f MiB", label,
                     (v.0 - u.0) * 100 / (ProcessInfo.processInfo.systemUptime - start), v.1, v.2))
    }
    @MainActor static func main() async {
        precondition(ProcessInfo.processInfo.environment["RAVE_QA_OFFSCREEN"] == "1")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        var failures = 0
        for cycle in 1...4 {
            var window: NSWindow? = NSWindow(contentRect: NSRect(x:0,y:0,width:900,height:640),
                styleMask: [.titled,.resizable,.closable,.miniaturizable], backing: .buffered, defer: false)
            window!.isReleasedWhenClosed = false
            let chrome = HoveringGlassWindowAccessor.AccessorView()
            window!.contentView!.addSubview(chrome)
            window!.contentView!.layoutSubtreeIfNeeded()
            let start = ProcessInfo.processInfo.systemUptime
            for _ in 0..<120 { chrome.configureIfAttached() }
            let ms = (ProcessInfo.processInfo.systemUptime - start)*1000
            let ok = !window!.isVisible && !window!.isMovableByWindowBackground && window!.styleMask.contains(.resizable)
            if !ok { failures += 1 }
            print(String(format:"cycle %d 120 same-window updates %.3f ms physical %.3f MiB chrome checks %@", cycle, ms,usage().1,ok ? "PASS":"FAIL"))
            if cycle == 4 { await idle("hidden window") }
            chrome.removeFromSuperview()
            window!.close(); window = nil
            try? await Task.sleep(nanoseconds: 160_000_000)
            print(String(format:"closed cycle %d footprint %.3f MiB",cycle,usage().1))
        }
        await idle("closed window")
        if failures > 0 { exit(1) }
    }
}

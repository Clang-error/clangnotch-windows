import WinSDK

/// The displays the notch can go on, the Mac's `NotchDetector` choice. One is kept by its
/// monitor's device path, which stays the same when it is plugged in again (the `\\.\DISPLAYn`
/// name doesn't), and named as Windows names it.
enum Displays {
    struct Display {
        let id: String
        let name: String
        let area: RECT
        let primary: Bool
    }

    /// The primary display, whichever it is.
    static let main = "main"

    /// Connected displays, the primary first.
    static func all() -> [Display] {
        let monitors = Self.monitors()
        let paths = Self.paths()
        return monitors.map { monitor in
            let path = paths[monitor.device]
            let number = monitor.device.reversed().prefix { $0.isNumber }.reversed()
            let name = path?.name.isEmpty == false ? path!.name : L("디스플레이 \(String(number))", "Display \(String(number))")
            return Display(id: path?.id ?? monitor.device, name: name, area: monitor.area, primary: monitor.primary)
        }.sorted { $0.primary && !$1.primary }
    }

    /// Where the notch goes for this choice: the chosen display's area in screen pixels, or the
    /// primary's while it is the choice or isn't connected. Worked out again only when the
    /// displays or the choice change.
    static func area(for choice: String) -> RECT {
        let monitors = Self.monitors()
        let key = monitors.map { "\($0.device) \($0.area.left) \($0.area.top) \($0.area.right) \($0.area.bottom)" }.joined(separator: "|")
        if let last, last.key == key, last.choice == choice { return last.area }
        let primary = monitors.first { $0.primary }?.area ?? RECT(left: 0, top: 0, right: LONG(GetSystemMetrics(SM_CXSCREEN)),
                                                                  bottom: LONG(GetSystemMetrics(SM_CYSCREEN)))
        let area = choice == main ? primary : all().first { $0.id == choice }?.area ?? primary
        last = (key, choice, area)
        return area
    }

    private static var last: (key: String, choice: String, area: RECT)?

    // MARK: Windows' lists

    private struct Monitor {
        let device: String
        let area: RECT
        let primary: Bool
    }

    private static var found: [Monitor] = []

    private static func monitors() -> [Monitor] {
        found = []
        EnumDisplayMonitors(nil, nil, { monitor, _, _, _ in
            var info = MONITORINFOEXW()
            info.cbSize = DWORD(MemoryLayout<MONITORINFOEXW>.size)
            let read = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: MONITORINFO.self, capacity: 1) { GetMonitorInfoW(monitor, $0) }
            }
            if read {
                Displays.found.append(Monitor(device: Displays.text(info.szDevice), area: info.rcMonitor,
                                              primary: info.dwFlags & DWORD(MONITORINFOF_PRIMARY) != 0))
            }
            return true
        }, 0)
        return found
    }

    /// By GDI device name: the monitor's device path and its name, from the display configuration.
    private static func paths() -> [String: (id: String, name: String)] {
        var pathCount: UINT32 = 0, modeCount: UINT32 = 0
        let flags = UINT32(QDC_ONLY_ACTIVE_PATHS)
        guard GetDisplayConfigBufferSizes(flags, &pathCount, &modeCount) == ERROR_SUCCESS, pathCount > 0 else { return [:] }
        var paths = [DISPLAYCONFIG_PATH_INFO](repeating: DISPLAYCONFIG_PATH_INFO(), count: Int(pathCount))
        var modes = [DISPLAYCONFIG_MODE_INFO](repeating: DISPLAYCONFIG_MODE_INFO(), count: Int(modeCount))
        guard QueryDisplayConfig(flags, &pathCount, &paths, &modeCount, &modes, nil) == ERROR_SUCCESS else { return [:] }
        var named: [String: (id: String, name: String)] = [:]
        for path in paths.prefix(Int(pathCount)) {
            var source = DISPLAYCONFIG_SOURCE_DEVICE_NAME()
            source.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME
            source.header.size = UINT32(MemoryLayout<DISPLAYCONFIG_SOURCE_DEVICE_NAME>.size)
            source.header.adapterId = path.sourceInfo.adapterId
            source.header.id = path.sourceInfo.id
            var target = DISPLAYCONFIG_TARGET_DEVICE_NAME()
            target.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME
            target.header.size = UINT32(MemoryLayout<DISPLAYCONFIG_TARGET_DEVICE_NAME>.size)
            target.header.adapterId = path.targetInfo.adapterId
            target.header.id = path.targetInfo.id
            guard info(&source) == ERROR_SUCCESS, info(&target) == ERROR_SUCCESS else { continue }
            named[text(source.viewGdiDeviceName)] = (text(target.monitorDevicePath), text(target.monitorFriendlyDeviceName))
        }
        return named
    }

    /// `DisplayConfigGetDeviceInfo` writes the whole packet after its header, so it gets the packet's own address.
    private static func info<Packet>(_ packet: inout Packet) -> LONG {
        withUnsafeMutablePointer(to: &packet) {
            $0.withMemoryRebound(to: DISPLAYCONFIG_DEVICE_INFO_HEADER.self, capacity: 1) { DisplayConfigGetDeviceInfo($0) }
        }
    }

    /// A fixed WCHAR array, as C structs carry them, up to its first null.
    private static func text<Tuple>(_ tuple: Tuple) -> String {
        withUnsafeBytes(of: tuple) { raw in
            let units = raw.assumingMemoryBound(to: UInt16.self)
            return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
        }
    }
}

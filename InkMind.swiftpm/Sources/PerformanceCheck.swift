import SwiftUI
import Darwin

struct ReaderMeasurement: Codable {
    var seconds = 0.0
    var memory = 0.0
    var peak = 0.0
    var charge: Double?
    var date = Date()
}

/// Optional session measurement. No polling task or requests to analytics
/// services. Reuse reader checkpoints, turns and foreground changes.
@MainActor final class PerformanceCheck {
    private var start: TimeInterval?
    private var initial: Float?
    private var previousMonitoring = false
    private var value = ReaderMeasurement()
    private var observer: NSObjectProtocol?
    static let key = "lastReadingMeasurement"

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let size = Int(count)
        let result = withUnsafeMutablePointer(to:&info) { pointer in
            pointer.withMemoryRebound(to:integer_t.self,capacity:size) { p in
                task_info(mach_task_self_,task_flavor_t(TASK_VM_INFO),p,&count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1048576 : 0
    }
    func begin() {
        guard start == nil, UserDefaults.standard.bool(forKey:"measureUsage") else { return }
        let device = UIDevice.current
        previousMonitoring = device.isBatteryMonitoringEnabled
        device.isBatteryMonitoringEnabled = true
        initial = device.batteryState == .unplugged && device.batteryLevel >= 0 ? device.batteryLevel : nil
        observer = NotificationCenter.default.addObserver(forName:UIDevice.batteryStateDidChangeNotification,object:device,queue:.main) { [weak self] _ in
            Task { @MainActor in
                if UIDevice.current.batteryState != .unplugged { self?.initial = nil }
            }
        }
        value = ReaderMeasurement()
        start = ProcessInfo.processInfo.systemUptime
        sample()
    }
    func sample() {
        guard let start else { return }
        value.seconds = ProcessInfo.processInfo.systemUptime - start
        value.memory = Self.footprintMB()
        value.peak = max(value.peak,value.memory)
    }
    func end() {
        guard start != nil else { return }
        defer {
            start = nil
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            UIDevice.current.isBatteryMonitoringEnabled = previousMonitoring
        }
        sample()
        let device = UIDevice.current
        if let initial, device.batteryState == .unplugged, device.batteryLevel >= 0, device.batteryLevel <= initial {
            value.charge = Double(initial - device.batteryLevel) * 100
        }
        if value.seconds >= 30, let data = try? JSONEncoder().encode(value) {
            UserDefaults.standard.set(data,forKey:Self.key)
        }
    }
}

struct UsagePanel: View {
    @AppStorage("measureUsage") private var measure = false
    private var last: ReaderMeasurement? {
        guard let data = UserDefaults.standard.data(forKey:PerformanceCheck.key) else { return nil }
        return try? JSONDecoder().decode(ReaderMeasurement.self,from:data)
    }
    var body: some View {
        VStack(alignment:.leading,spacing:10) {
            Toggle("Замер на iPad",isOn:$measure).font(.system(.title3,design:.serif))
            if let last {
                Text("Книга на экране · \(ReadingDates.duration(last.seconds)) · \(last.date.formatted(date:.abbreviated,time:.shortened))")
                if last.memory > 0 {
                    Text("Память при выходе · \(Int(last.memory)) МиБ   /   Максимум по замерам · \(Int(last.peak)) МиБ")
                }
                if let charge = last.charge {
                    Text("Заряд iPad снизился на \(Int(charge.rounded())) п. п.")
                    if last.seconds >= 1800 && charge >= 1 {
                        let rate = 3600 * charge / last.seconds
                        Text("Около \(rate,format:.number.precision(.fractionLength(1))) п. п. в час")
                    }
                } else { Text("При питании от кабеля разряд не измеряется.") }
            }
            Text("Для замера читайте от 30 минут без кабеля и вернитесь к полке. Учитывается весь iPad, включая экран, сеть и VPN. Память берётся только у InkMind. Результат сессии от 30 секунд сохраняется на устройстве.")
                .font(.footnote).foregroundStyle(.secondary)
        }.font(.subheadline)
    }
}

import Foundation
import UIKit
import Contacts
import Photos
import EventKit
import AVFoundation

// MARK: - 一个工具

struct AgentTool {
    let name: String
    let description: String
    let schema: JSONValue
    let run: @MainActor ([String: Any]) async -> String
}

// MARK: - 注册表

final class ToolRegistry {
    static let shared = ToolRegistry()

    lazy var tools: [AgentTool] = makeTools()

    var schemas: [ToolSchema] {
        let usable = tools.filter { tool in
            if tool.name.hasPrefix("control_"), !AppSettings.shared.remoteControlEnabled { return false }
            return true
        }
        return usable.map {
            ToolSchema(function: .init(name: $0.name, description: $0.description, parameters: $0.schema))
        }
    }

    func run(name: String, arguments: String) async -> String {
        guard let tool = tools.first(where: { $0.name == name }) else {
            return "没有名为 \(name) 的工具。"
        }
        if tool.name.hasPrefix("control_"), !AppSettings.shared.remoteControlEnabled {
            return "用户关掉了「设备操控」开关，这个能力现在不可用。"
        }
        let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? [String: Any] ?? [:]
        return await tool.run(args)
    }
}

// MARK: - 小工具

private func schemaObject(_ properties: [String: JSONValue], required: [String] = []) -> JSONValue {
    .object([
        "type": .string("object"),
        "properties": .object(properties),
        "required": .array(required.map { .string($0) })
    ])
}

private func stringProperty(_ description: String) -> JSONValue {
    .object(["type": .string("string"), "description": .string(description)])
}

private func numberProperty(_ description: String) -> JSONValue {
    .object(["type": .string("number"), "description": .string(description)])
}

private enum DateFormat {
    static let short: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "MM-dd HH:mm"; return f
    }()
    static let day: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; return f
    }()
    static let time: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    static let minute: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f
    }()
}

private enum PhotoLibrary {
    static func recent(limit: Int) -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = limit
        return PHAsset.fetchAssets(with: options)
    }

    static func imageData(for asset: PHAsset) async -> Data? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.isNetworkAccessAllowed = true
            options.version = .current
            options.deliveryMode = .highQualityFormat
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }
}

final class Speaker {
    static let shared = Speaker()
    private let synthesizer = AVSpeechSynthesizer()

    func speak(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "zh-CN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.stopSpeaking(at: .immediate)
        synthesizer.speak(utterance)
    }
}

// MARK: - 工具实现

private func makeTools() -> [AgentTool] {

    // 1. 设备信息
    let deviceInfo = AgentTool(
        name: "get_device_info",
        description: "读取当前设备的机型、系统版本、电量、存储空间、屏幕尺寸。用户问「我手机还剩多少电 / 多少空间」时调用。",
        schema: schemaObject([:])
    ) { _ in
        let device = UIDevice.current
        device.isBatteryMonitoringEnabled = true
        let battery = device.batteryLevel < 0 ? "未知" : "\(Int(device.batteryLevel * 100))%"

        var free = "未知"
        var total = "未知"
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()) {
            if let value = attrs[.systemFreeSize] as? NSNumber {
                free = ByteCountFormatter.string(fromByteCount: value.int64Value, countStyle: .file)
            }
            if let value = attrs[.systemSize] as? NSNumber {
                total = ByteCountFormatter.string(fromByteCount: value.int64Value, countStyle: .file)
            }
        }

        let bounds = UIScreen.main.bounds
        return """
        {"本机名称":"\(device.name)","机型":"\(device.model)","系统":"\(device.systemName) \(device.systemVersion)","电量":"\(battery)","可用存储":"\(free)","总存储":"\(total)","屏幕点尺寸":"\(Int(bounds.width))x\(Int(bounds.height))","说明":"iOS 16 之后系统对普通 App 只返回通用名称（iPhone / iPad），App 无法读取或修改真实的本机名称"}
        """
    }

    // 2. 通讯录
    let searchContacts = AgentTool(
        name: "search_contacts",
        description: "在通讯录里按姓名搜索联系人，返回姓名和电话号码。用户问「帮我找某某的电话」时调用。",
        schema: schemaObject(["query": stringProperty("姓名关键词，留空则返回前 15 个联系人")], required: ["query"])
    ) { args in
        let query = (args["query"] as? String) ?? ""
        let store = CNContactStore()
        do {
            let granted = try await store.requestAccess(for: .contacts)
            guard granted else {
                return "通讯录权限被拒绝。去 设置 → 小深 → 通讯录 里打开。"
            }
            let keys: [CNKeyDescriptor] = [
                CNContactGivenNameKey as CNKeyDescriptor,
                CNContactFamilyNameKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor
            ]
            let predicate: NSPredicate = query.isEmpty
                ? NSPredicate(value: true)
                : CNContact.predicateForContacts(matchingName: query)

            let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keys)
            guard !contacts.isEmpty else { return "没有找到匹配的联系人。" }

            let lines = contacts.prefix(15).map { contact -> String in
                let name = "\(contact.familyName)\(contact.givenName)"
                let numbers = contact.phoneNumbers
                    .map { $0.value.stringValue }
                    .joined(separator: " / ")
                let display = name.isEmpty ? contact.organizationName : name
                return "- \(display.isEmpty ? "（无名）" : display)：\(numbers.isEmpty ? "无号码" : numbers)"
            }
            return lines.joined(separator: "\n")
        } catch {
            return "读取通讯录失败：\(error.localizedDescription)"
        }
    }

    // 3. 最近照片
    let recentPhotos = AgentTool(
        name: "recent_photos",
        description: "列出相册里最近的照片，返回序号、拍摄时间和类型。序号可以传给 ocr_photo 用来识别其中的文字。",
        schema: schemaObject(["limit": numberProperty("返回几张，默认 10，最多 30")])
    ) { args in
        let raw = (args["limit"] as? Double) ?? 10
        let limit = min(max(Int(raw), 1), 30)

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "相册权限被拒绝。去 设置 → 小深 → 照片 里打开。"
        }

        let assets = PhotoLibrary.recent(limit: limit)
        guard assets.count > 0 else { return "相册里没有照片。" }

        var lines: [String] = []
        assets.enumerateObjects { asset, index, _ in
            let date = asset.creationDate.map { DateFormat.short.string(from: $0) } ?? "未知时间"
            let kind = asset.mediaType == .video ? "视频" : "照片"
            let hint = asset.mediaType == .image ? "，可以 OCR" : ""
            lines.append("\(index). \(date) · \(kind) · \(asset.pixelWidth)x\(asset.pixelHeight)\(hint)")
        }
        return lines.joined(separator: "\n")
    }

    // 4. 照片 OCR
    let ocrPhoto = AgentTool(
        name: "ocr_photo",
        description: "对相册里最近的第 N 张照片（序号来自 recent_photos）做文字识别，返回识别到的文字。",
        schema: schemaObject(["index": numberProperty("照片序号，从 0 开始")], required: ["index"])
    ) { args in
        let index = Int((args["index"] as? Double) ?? 0)

        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return "相册权限被拒绝。"
        }

        let assets = PhotoLibrary.recent(limit: 200)
        guard index >= 0, index < assets.count else {
            return "序号超出范围，相册里目前只能访问 \(assets.count) 张。"
        }
        let asset = assets.object(at: index)
        guard asset.mediaType == .image else {
            return "第 \(index) 项不是照片。"
        }
        guard let data = await PhotoLibrary.imageData(for: asset),
              let image = UIImage(data: data),
              let cgImage = image.cgImage else {
            return "读取这张照片失败。"
        }

        do {
            let text = try await OCR.recognize(cgImage: cgImage)
            return text.isEmpty ? "这张照片里没有识别到文字。" : text
        } catch {
            return "识别失败：\(error.localizedDescription)"
        }
    }

    // 5. 今日日程
    let todaySchedule = AgentTool(
        name: "today_schedule",
        description: "读取今天（或指定日期）的日历日程。",
        schema: schemaObject(["date": stringProperty("日期，格式 yyyy-MM-dd，留空表示今天")])
    ) { args in
        let store = EKEventStore()
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = (try? await store.requestFullAccessToEvents()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .event)) ?? false
        }
        guard granted else {
            return "日历权限被拒绝。去 设置 → 小深 → 日历 里打开。"
        }

        var day = Date()
        if let text = args["date"] as? String, let parsed = DateFormat.day.date(from: text) {
            day = parsed
        }

        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        guard let end = calendar.date(byAdding: .day, value: 1, to: start) else {
            return "日期算不出来。"
        }

        let events = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
            .sorted { $0.startDate < $1.startDate }
        guard !events.isEmpty else { return "这一天没有日程。" }

        return events.map { event in
            let time = event.isAllDay
                ? "全天"
                : "\(DateFormat.time.string(from: event.startDate))-\(DateFormat.time.string(from: event.endDate))"
            return "- \(time) \(event.title ?? "无标题")"
        }.joined(separator: "\n")
    }

    // 6. 新建提醒
    let createReminder = AgentTool(
        name: "create_reminder",
        description: "在提醒事项里新建一条待办。",
        schema: schemaObject([
            "title": stringProperty("要做的事"),
            "due": stringProperty("截止时间，格式 yyyy-MM-dd HH:mm，可以留空")
        ], required: ["title"])
    ) { args in
        let title = (args["title"] as? String) ?? ""
        guard !title.isEmpty else { return "标题不能为空。" }

        let store = EKEventStore()
        let granted: Bool
        if #available(iOS 17.0, *) {
            granted = (try? await store.requestFullAccessToReminders()) ?? false
        } else {
            granted = (try? await store.requestAccess(to: .reminder)) ?? false
        }
        guard granted else {
            return "提醒事项权限被拒绝。去 设置 → 小深 → 提醒事项 里打开。"
        }
        guard let calendar = store.defaultCalendarForNewReminders() else {
            return "没有默认的提醒列表。"
        }

        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.calendar = calendar
        if let text = args["due"] as? String, let date = DateFormat.minute.date(from: text) {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: date
            )
            reminder.addAlarm(EKAlarm(absoluteDate: date))
        }

        do {
            try store.save(reminder, commit: true)
            return "已经在「\(calendar.title)」里建好：\(title)"
        } catch {
            return "新建失败：\(error.localizedDescription)"
        }
    }

    // 7. 剪贴板
    let clipboard = AgentTool(
        name: "clipboard",
        description: "读取或写入系统剪贴板。",
        schema: schemaObject([
            "action": .object([
                "type": .string("string"),
                "enum": .array([.string("read"), .string("write")]),
                "description": .string("read 读取，write 写入")
            ]),
            "text": stringProperty("action 为 write 时要写入的内容")
        ], required: ["action"])
    ) { args in
        let action = (args["action"] as? String) ?? "read"
        if action == "write" {
            let text = (args["text"] as? String) ?? ""
            UIPasteboard.general.string = text
            return "已写入剪贴板，共 \(text.count) 个字。"
        }
        if let text = UIPasteboard.general.string, !text.isEmpty {
            return "剪贴板内容：\n\(text)"
        }
        return "剪贴板是空的。"
    }

    // 8. 打开 App
    let openApp = AgentTool(
        name: "open_app",
        description: "通过 URL Scheme 打开手机上的 App，比如微信、支付宝、抖音、哔哩哔哩、淘宝、设置、快捷指令。",
        schema: schemaObject(["target": stringProperty("App 名称或 URL Scheme，例如 微信 / weixin://")], required: ["target"])
    ) { args in
        let target = ((args["target"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return "要打开哪个 App？" }

        let map: [String: String] = [
            "微信": "weixin://", "wechat": "weixin://",
            "支付宝": "alipay://", "alipay": "alipay://",
            "抖音": "snssdk1128://", "douyin": "snssdk1128://",
            "哔哩哔哩": "bilibili://", "b站": "bilibili://", "bilibili": "bilibili://",
            "淘宝": "taobao://", "taobao": "taobao://",
            "知乎": "zhihu://", "zhihu": "zhihu://",
            "微博": "weibo://", "weibo": "weibo://",
            "qq": "mqq://",
            "快捷指令": "shortcuts://", "shortcuts": "shortcuts://",
            "设置": UIApplication.openSettingsURLString
        ]

        let scheme = map[target] ?? map[target.lowercased()] ?? target
        guard let url = URL(string: scheme) else {
            return "这个地址不合法：\(scheme)"
        }
        let opened = await UIApplication.shared.open(url)
        return opened
            ? "已打开 \(target)"
            : "打不开 \(target)，可能没装这个 App，或者没在 LSApplicationQueriesSchemes 里登记。"
    }

    // 9. 打电话
    let callNumber = AgentTool(
        name: "call_number",
        description: "跳转到电话 App 并填好号码，用户需要自己按一下拨号键（iOS 不允许 App 直接拨号）。",
        schema: schemaObject(["number": stringProperty("电话号码")], required: ["number"])
    ) { args in
        let raw = (args["number"] as? String) ?? ""
        let digits = raw.filter { $0.isNumber || $0 == "+" }
        guard !digits.isEmpty, let url = URL(string: "tel://\(digits)") else {
            return "号码不对。"
        }
        let opened = await UIApplication.shared.open(url)
        return opened ? "已跳转到拨号界面：\(digits)" : "打不开电话。"
    }

    // 10. 发短信
    let sendSMS = AgentTool(
        name: "send_sms",
        description: "跳转到信息 App 并填好收件人，用户自己按发送。",
        schema: schemaObject(["number": stringProperty("手机号")], required: ["number"])
    ) { args in
        let raw = (args["number"] as? String) ?? ""
        let digits = raw.filter { $0.isNumber || $0 == "+" }
        guard !digits.isEmpty, let url = URL(string: "sms:\(digits)") else {
            return "号码不对。"
        }
        let opened = await UIApplication.shared.open(url)
        return opened ? "已跳转到信息界面：\(digits)" : "打不开信息。"
    }

    // 11. 朗读
    let speak = AgentTool(
        name: "speak",
        description: "用系统语音把一段话读出来。",
        schema: schemaObject(["text": stringProperty("要朗读的内容")], required: ["text"])
    ) { args in
        let text = (args["text"] as? String) ?? ""
        guard !text.isEmpty else { return "没有要读的内容。" }
        Speaker.shared.speak(text)
        return "正在朗读。"
    }

    // MARK: - 记忆

    // 12. 记住一件事
    let remember = AgentTool(
        name: "remember",
        description: "把值得长期记住的信息写进记忆库（跨对话生效）。用户说「记住…」「以后都…」「我是…」这类稳定信息时调用。不要记一次性的临时任务。",
        schema: schemaObject(["content": stringProperty("要记住的一句话，中文陈述句，不超过 40 字")], required: ["content"])
    ) { args in
        let text = (args["content"] as? String) ?? ""
        let added = MemoryStore.shared.add(text, source: "对话")
        if added {
            return "已记住：\(text)"
        }
        return "这条记忆已经有了，没有重复添加。"
    }

    // 13. 回忆
    let recall = AgentTool(
        name: "recall_memory",
        description: "列出记忆库里所有内容。用户问「你记得我什么」「我的偏好是什么」时调用。",
        schema: schemaObject([:])
    ) { _ in
        MemoryStore.shared.dump()
    }

    // MARK: - 设备操控（WebDriverAgent）

    // 14. 探测连接
    let controlStatus = AgentTool(
        name: "control_status",
        description: "检查能不能操控这台设备（WebDriverAgent 是否在线）。用户让你点屏幕、操作 App 之前，先调它确认一次。",
        schema: schemaObject([:])
    ) { _ in
        do {
            let status = try await WDAClient.shared.status()
            let app = (try? await WDAClient.shared.activeApp()) ?? ""
            return "\(status)\n\(app)"
        } catch {
            return error.localizedDescription
        }
    }

    // 15. 看屏幕
    let controlScreen = AgentTool(
        name: "control_screen",
        description: "读取当前屏幕上有哪些可点按的元素（文字、按钮、开关），以及屏幕尺寸。操作前先看一次，再决定点哪里。",
        schema: schemaObject([:])
    ) { _ in
        do {
            return try await WDAClient.shared.screenSummary()
        } catch {
            return error.localizedDescription
        }
    }

    // 16. 按文字点
    let controlTapText = AgentTool(
        name: "control_tap_text",
        description: "点按屏幕上文字匹配的按钮或选项。比如「设置」「完成」「Wi-Fi」。找不到时改用坐标点按。",
        schema: schemaObject(["text": stringProperty("屏幕上看到的文字")], required: ["text"])
    ) { args in
        let text = (args["text"] as? String) ?? ""
        do {
            return try await WDAClient.shared.tapText(text)
        } catch {
            return error.localizedDescription
        }
    }

    // 17. 坐标点
    let controlTap = AgentTool(
        name: "control_tap",
        description: "按坐标点按屏幕。坐标原点在左上角，单位是点（point）。不确定位置时先用 control_screen 看尺寸。",
        schema: schemaObject([
            "x": numberProperty("横坐标"),
            "y": numberProperty("纵坐标")
        ], required: ["x", "y"])
    ) { args in
        let x = (args["x"] as? NSNumber)?.doubleValue ?? 0
        let y = (args["y"] as? NSNumber)?.doubleValue ?? 0
        do {
            return try await WDAClient.shared.tap(x: x, y: y)
        } catch {
            return error.localizedDescription
        }
    }

    // 18. 输入文字
    let controlType = AgentTool(
        name: "control_type",
        description: "往当前焦点里输入文字，或者先点某个输入框再输入。",
        schema: schemaObject([
            "text": stringProperty("要输入的内容"),
            "into": stringProperty("可选：输入框的提示文字或标签。留空则直接往当前焦点输入")
        ], required: ["text"])
    ) { args in
        let text = (args["text"] as? String) ?? ""
        let into = (args["into"] as? String) ?? ""
        do {
            if into.isEmpty {
                return try await WDAClient.shared.type(text)
            }
            return try await WDAClient.shared.type(into: into, text: text)
        } catch {
            return error.localizedDescription
        }
    }

    // 19. 滑动
    let controlSwipe = AgentTool(
        name: "control_swipe",
        description: "滑动屏幕，用于翻页、下拉刷新、滚动列表。",
        schema: schemaObject([
            "from_x": numberProperty("起点横坐标"),
            "from_y": numberProperty("起点纵坐标"),
            "to_x": numberProperty("终点横坐标"),
            "to_y": numberProperty("终点纵坐标")
        ], required: ["from_x", "from_y", "to_x", "to_y"])
    ) { args in
        let fx = (args["from_x"] as? NSNumber)?.doubleValue ?? 0
        let fy = (args["from_y"] as? NSNumber)?.doubleValue ?? 0
        let tx = (args["to_x"] as? NSNumber)?.doubleValue ?? 0
        let ty = (args["to_y"] as? NSNumber)?.doubleValue ?? 0
        do {
            return try await WDAClient.shared.swipe(fromX: fx, fromY: fy, toX: tx, toY: ty)
        } catch {
            return error.localizedDescription
        }
    }

    // 20. 启动 App
    let controlLaunch = AgentTool(
        name: "control_launch_app",
        description: "按 bundle id 启动一个 App 并切到前台。例如设置 com.apple.Preferences、Safari com.apple.mobilesafari、备忘录 com.apple.mobilenotes。",
        schema: schemaObject(["bundle_id": stringProperty("App 的 bundle id")], required: ["bundle_id"])
    ) { args in
        let bundle = (args["bundle_id"] as? String) ?? ""
        guard !bundle.isEmpty else { return "没有给 bundle id。" }
        do {
            return try await WDAClient.shared.launch(bundleId: bundle)
        } catch {
            return error.localizedDescription
        }
    }

    // 21. 回主屏
    let controlHome = AgentTool(
        name: "control_home",
        description: "回到主屏幕（相当于按下 Home 手势）。",
        schema: schemaObject([:])
    ) { _ in
        do {
            return try await WDAClient.shared.home()
        } catch {
            return error.localizedDescription
        }
    }

    return [
        deviceInfo,
        searchContacts,
        recentPhotos,
        ocrPhoto,
        todaySchedule,
        createReminder,
        clipboard,
        openApp,
        callNumber,
        sendSMS,
        speak,
        remember,
        recall,
        controlStatus,
        controlScreen,
        controlTapText,
        controlTap,
        controlType,
        controlSwipe,
        controlLaunch,
        controlHome
    ]
}

import Foundation
import UIKit

// MARK: - 错误

enum WDAError: LocalizedError {
    case badURL(String)
    case notRunning(String)
    case http(Int, String)
    case noSession
    case elementNotFound(String)

    var errorDescription: String? {
        switch self {
        case .badURL(let value):
            return "WDA 地址不对：\(value)"
        case .notRunning(let detail):
            return "连不上 WebDriverAgent（\(detail)）。先在 iPad 上打开 WebDriverAgentRunner，等它显示 ServerURLHere 再试。"
        case .http(let code, let body):
            return "WDA 返回 \(code)：\(body.prefix(200))"
        case .noSession:
            return "还没有建立 WDA 会话。"
        case .elementNotFound(let name):
            return "屏幕上没找到「\(name)」这个元素。"
        }
    }
}

// MARK: - 直接跟 WebDriverAgent 说话

/// 走 W3C WebDriver 协议。指向设备上的 WDA（默认 127.0.0.1:8100），
/// 也可以指向电脑上 Appium 的 4723，协议一致。
final class WDAClient {
    static let shared = WDAClient()

    private var sessionID: String?
    private var sessionBundle: String?
    private let urlSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 40
        config.waitsForConnectivity = false
        return URLSession(configuration: config)
    }()

    private var baseURL: String {
        AppSettings.shared.wdaURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: 底层请求

    private func request(_ method: String,
                         _ path: String,
                         body: [String: Any]? = nil) async throws -> Any {

        let root = baseURL.hasSuffix("/") ? String(baseURL.dropLast()) : baseURL
        guard let url = URL(string: root + path) else {
            throw WDAError.badURL(baseURL)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            throw WDAError.notRunning(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse else {
            throw WDAError.notRunning("没有响应")
        }

        let text = String(data: data, encoding: .utf8) ?? ""

        guard (200...299).contains(http.statusCode) else {
            throw WDAError.http(http.statusCode, text)
        }

        guard !data.isEmpty else { return [:] }

        let json = (try? JSONSerialization.jsonObject(with: data)) ?? [:]
        // W3C 把结果放在 value 里，错误也放在 value.error
        if let dict = json as? [String: Any],
           let value = dict["value"] as? [String: Any],
           let error = value["error"] as? String {
            throw WDAError.http(http.statusCode, (value["message"] as? String) ?? error)
        }
        return json
    }

    private func valueOf(_ json: Any) -> Any? {
        if let dict = json as? [String: Any] {
            if let value = dict["value"] { return value }
        }
        return json
    }

    // MARK: 状态

    func status() async throws -> String {
        let json = try await request("GET", "/status")
        guard let value = valueOf(json) as? [String: Any] else { return "WDA 在线" }
        let ready = value["ready"] as? Bool ?? false
        let message = value["message"] as? String ?? ""
        let build = (value["build"] as? [String: Any])?["version"] as? String ?? "未知"
        return "WDA 在线：ready=\(ready)，版本 \(build)，\(message)"
    }

    // MARK: 会话

    @discardableResult
    func ensureSession(bundleId: String? = nil) async throws -> String {
        if let sessionID, sessionBundle == bundleId {
            return sessionID
        }
        if sessionID != nil {
            try? await endSession()
        }

        var always: [String: Any] = ["platformName": "iOS"]
        if let bundleId, !bundleId.isEmpty {
            always["bundleId"] = bundleId
        }

        let body: [String: Any] = [
            "capabilities": [
                "alwaysMatch": always,
                "firstMatch": [[:]]
            ]
        ]

        let json = try await request("POST", "/session", body: body)

        var id: String?
        if let dict = json as? [String: Any] {
            id = dict["sessionId"] as? String
            if id == nil, let value = dict["value"] as? [String: Any] {
                id = value["sessionId"] as? String
            }
        }
        guard let id, !id.isEmpty else {
            throw WDAError.http(500, "建立会话失败，没有拿到 sessionId")
        }
        sessionID = id
        sessionBundle = bundleId
        return id
    }

    func endSession() async throws {
        guard let sessionID else { return }
        _ = try? await request("DELETE", "/session/\(sessionID)")
        self.sessionID = nil
        self.sessionBundle = nil
    }

    // MARK: 屏幕信息

    func windowSize() async throws -> CGSize {
        let id = try await ensureSession()
        let json = try await request("GET", "/session/\(id)/window/size")
        guard let value = valueOf(json) as? [String: Any],
              let width = (value["width"] as? NSNumber)?.doubleValue,
              let height = (value["height"] as? NSNumber)?.doubleValue else {
            return UIScreen.main.bounds.size
        }
        return CGSize(width: width, height: height)
    }

    /// 当前界面截图，返回 PNG
    func screenshot() async throws -> Data {
        let id = try await ensureSession()
        let json = try await request("GET", "/session/\(id)/screenshot")
        guard let base64 = valueOf(json) as? String,
              let data = Data(base64Encoded: base64) else {
            throw WDAError.http(500, "截图解码失败")
        }
        return data
    }

    /// 可读的界面结构摘要，喂给模型用
    func screenSummary(limit: Int = 50) async throws -> String {
        let id = try await ensureSession()
        let size = try await windowSize()
        let json = try await request("GET", "/session/\(id)/source")
        let xml = (valueOf(json) as? String) ?? ""

        var seen = Set<String>()
        var rows: [String] = []

        for chunk in xml.split(separator: ">") {
            let line = String(chunk)
            guard line.contains("type=") else { continue }

            let type = attribute("type", in: line) ?? "元素"
            let label = attribute("label", in: line) ?? ""
            let name = attribute("name", in: line) ?? ""
            let value = attribute("value", in: line) ?? ""

            let title = [label, name, value]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0.count < 40 } ?? ""

            guard !title.isEmpty else { continue }

            let key = "\(type)#\(title)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let visible = line.contains("visible=\"true\"")
            rows.append("\(type) 「\(title)」\(visible ? "" : "（不可见）")")
            if rows.count >= limit { break }
        }

        let header = "屏幕 \(Int(size.width))×\(Int(size.height))，共识别到 \(rows.count) 个元素"
        guard !rows.isEmpty else {
            return header + "\n（没有读到带文字的元素，可能需要直接给坐标点按）"
        }
        return header + "\n" + rows.joined(separator: "\n")
    }

    private func attribute(_ key: String, in line: String) -> String? {
        let pattern = "\(key)=\"([^\"]*)\""
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(line.startIndex..., in: line)
        guard let match = regex.firstMatch(in: line, range: range),
              match.numberOfRanges > 1,
              let result = Range(match.range(at: 1), in: line) else { return nil }
        return String(line[result])
    }

    // MARK: 找元素

    /// 依次用 accessibility id、name、label、predicate 找，找到就返回元素 id
    func findElement(_ text: String) async throws -> String {
        let id = try await ensureSession()
        let strategies: [(String, String)] = [
            ("accessibility id", text),
            ("name", text),
            ("label", text),
            ("predicate string", "label CONTAINS '\(text)' OR name CONTAINS '\(text)'")
        ]

        for (using, value) in strategies {
            let body: [String: Any] = ["using": using, "value": value]
            let json = try await request("POST", "/session/\(id)/element", body: body)
            if let dict = json as? [String: Any] {
                if let element = dict["value"] as? [String: Any],
                   let key = element.values.compactMap({ $0 as? String }).first,
                   !key.isEmpty {
                    return key
                }
                // 老格式：value 直接是元素 id 字符串
                if let key = dict["value"] as? String, !key.isEmpty {
                    return key
                }
                if let key = dict["ELEMENT"] as? String, !key.isEmpty {
                    return key
                }
            }
        }
        throw WDAError.elementNotFound(text)
    }

    // MARK: 动作

    func tapText(_ text: String) async throws -> String {
        let id = try await ensureSession()
        let element = try await findElement(text)
        _ = try await request("POST", "/session/\(id)/element/\(element)/click")
        return "已点按「\(text)」"
    }

    func tap(x: Double, y: Double) async throws -> String {
        let id = try await ensureSession()
        _ = try await request("POST", "/session/\(id)/wda/tap/0", body: ["x": x, "y": y])
        return "已点按坐标 (\(Int(x)), \(Int(y)))"
    }

    func type(_ text: String) async throws -> String {
        let id = try await ensureSession()
        _ = try await request("POST", "/session/\(id)/wda/keys", body: ["value": Array(text)])
        return "已输入：\(text)"
    }

    func type(into label: String, text: String) async throws -> String {
        let id = try await ensureSession()
        let element = try await findElement(label)
        _ = try await request("POST", "/session/\(id)/element/\(element)/click")
        _ = try await request("POST", "/session/\(id)/element/\(element)/value",
                              body: ["text": text, "value": Array(text)])
        return "已在「\(label)」里输入：\(text)"
    }

    func swipe(fromX: Double, fromY: Double, toX: Double, toY: Double, duration: Double = 0.3) async throws -> String {
        let id = try await ensureSession()
        let body: [String: Any] = [
            "fromX": fromX, "fromY": fromY,
            "toX": toX, "toY": toY,
            "duration": duration
        ]
        _ = try await request("POST", "/session/\(id)/wda/dragfromtoforduration", body: body)
        return "已滑动：从 (\(Int(fromX)), \(Int(fromY))) 到 (\(Int(toX)), \(Int(toY)))"
    }

    func launch(bundleId: String) async throws -> String {
        let id = try await ensureSession()
        _ = try await request("POST", "/session/\(id)/wda/apps/launch", body: ["bundleId": bundleId])
        return "已启动 \(bundleId)"
    }

    func home() async throws -> String {
        let id = try await ensureSession()
        _ = try await request("POST", "/session/\(id)/wda/homescreen")
        return "已回到主屏幕"
    }

    func activeApp() async throws -> String {
        let id = try await ensureSession()
        let json = try await request("GET", "/session/\(id)/wda/activeAppInfo")
        guard let value = valueOf(json) as? [String: Any] else { return "读不到前台 App" }
        let bundle = value["bundleId"] as? String ?? "未知"
        let name = value["name"] as? String ?? ""
        return "前台 App：\(name)（\(bundle)）"
    }
}
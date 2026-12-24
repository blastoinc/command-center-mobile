import AVFoundation
import CarPlay
import Flutter
import Speech
import UserNotifications

// The scenes share a Dart engine, but each has its own provisioned session.
final class CommandCenter: NSObject, AVSpeechSynthesizerDelegate, UNUserNotificationCenterDelegate {
    static let shared = CommandCenter()
    private let speech = AVSpeechSynthesizer()
    private let audio = AVAudioEngine()
    private var recognition: SFSpeechRecognitionTask?
    private var listening: FlutterResult?
    private var speaking: FlutterResult?
    private var known = Set<String>()
    weak var scene: CarScene?
    private(set) var channel: FlutterMethodChannel?

    func register(_ messenger: FlutterBinaryMessenger, session: @escaping (Bool) -> String?) {
        let bridge = FlutterMethodChannel(name: "dev.blasto.command.center/native", binaryMessenger: messenger)
        channel = bridge
        speech.delegate = self
        let notifications = UNUserNotificationCenter.current()
        notifications.delegate = self
        notifications.requestAuthorization(options: [.alert,.sound,.badge]) { _,_ in }
        bridge.setMethodCallHandler { [weak self] call, reply in
            guard let self else { return }
            switch call.method {
            case "session": reply(session(false))
            case "carplaySession": reply(session(true))
            case "coreSession": self.store(reply) { try SessionVault.read(SessionVault.core) }
            case "adoptCoreSession":
                self.store(reply) {
                    try SessionVault.save(call.arguments as? String ?? "", SessionVault.core)
                    try SessionVault.remove([SessionVault.mobile, SessionVault.carplay])
                    return nil
                }
            case "saveCoreSession":
                self.store(reply) {
                    try SessionVault.save(call.arguments as? String ?? "", SessionVault.core)
                    return nil
                }
            case "clearSessions":
                self.store(reply) {
                    try SessionVault.remove([SessionVault.core, SessionVault.mobile, SessionVault.carplay])
                    return nil
                }
            case "themePreference":
                reply(UserDefaults.standard.string(forKey: "theme_preference") ?? "system")
            case "saveThemePreference":
                let value = call.arguments as? String ?? "system"
                UserDefaults.standard.set(["system", "light", "dark"].contains(value) ? value : "system",
                    forKey: "theme_preference")
                reply(nil)
            case "openUrl":
                guard let text = call.arguments as? String, let url = URL(string: text), url.scheme == "https" else {
                    reply(false); return
                }
                DispatchQueue.main.async {
                    UIApplication.shared.open(url, options: [:]) { opened in reply(opened) }
                }
            case "isCarplayConnected": reply(self.scene != nil)
            case "speak":
                guard let text = call.arguments as? String, self.speaking == nil else {
                    reply(FlutterError(code: "busy", message: nil, details: nil)); return
                }
                self.speaking = reply
                let message = AVSpeechUtterance(string: text)
                message.voice = AVSpeechSynthesisVoice(language: Locale.preferredLanguages.first)
                self.speech.speak(message)
            case "listen":
                SFSpeechRecognizer.requestAuthorization { status in
                    DispatchQueue.main.async {
                        guard status == .authorized, self.listening == nil else {
                            reply(FlutterError(code: "voice", message: nil, details: nil)); return
                        }
                        self.listen(call.arguments as? String ?? "en", reply)
                    }
                }
            case "attention":
                self.notify(call.arguments as? [String:Any] ?? [:])
                self.scene?.refresh()
                reply(nil)
            default: reply(FlutterMethodNotImplemented)
            }
        }
    }

    private func store(_ reply: FlutterResult, _ work: () throws -> String?) {
        do { reply(try work()) }
        catch { reply(FlutterError(code: "storage", message: nil, details: nil)) }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let done = speaking
        speaking = nil
        done?(nil)
    }

    private func listen(_ language: String, _ reply: @escaping FlutterResult) {
        let session = AVAudioSession.sharedInstance()
        listening = reply
        do {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker])
            try session.setActive(true)
            let buffer = SFSpeechAudioBufferRecognitionRequest()
            buffer.shouldReportPartialResults = false
            guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language)), recognizer.isAvailable else {
                listening = nil
                reply(FlutterError(code: "unavailable", message: nil, details: nil)); return
            }
            let input = audio.inputNode
            input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { data,_ in
                buffer.append(data)
            }
            try audio.start()
            recognition = recognizer.recognitionTask(with: buffer) { [weak self] result, error in
                if error != nil || result?.isFinal == true {
                    self?.finish(result?.bestTranscription.formattedString ?? "")
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 9) { buffer.endAudio() }
        } catch { finish("") }
    }

    private func finish(_ text: String) {
        guard let done = listening else { return }
        listening = nil
        audio.stop()
        audio.inputNode.removeTap(onBus: 0)
        recognition?.cancel()
        recognition = nil
        done(text)
    }

    private func notify(_ data: [String:Any]) {
        let center = UNUserNotificationCenter.current()
        let action = UNNotificationAction(identifier: "review", title: data["open"] as? String ?? "Command Center Mobile", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: "urgent", actions: [action], intentIdentifiers: [])])
        var ids = Set<String>()
        for row in data["items"] as? [[String:Any]] ?? [] {
            guard let id = row["id"] as? String else { continue }
            ids.insert(id)
            if known.contains(id) { continue }
            let content = UNMutableNotificationContent()
            content.title = "Command Center Mobile"
            content.body = row["title"] as? String ?? ""
            content.categoryIdentifier = "urgent"
            content.sound = .default
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
        center.removeDeliveredNotifications(withIdentifiers: Array(known.subtracting(ids)))
        known = ids
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        channel?.invokeMethod("notification", arguments: response.notification.request.identifier)
        done()
    }
}

final class CarScene: UIResponder, CPTemplateApplicationSceneDelegate {
    private weak var display: CPInterfaceController?
    private var menu: CPListTemplate?
    private var urgent: CPListTemplate?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didConnect controller: CPInterfaceController) {
        display = controller
        CommandCenter.shared.scene = self
        CommandCenter.shared.channel?.invokeMethod("carplayConnected", arguments: nil)
        refresh()
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene, didDisconnectInterfaceController controller: CPInterfaceController) {
        guard display === controller else { return }
        display = nil
        menu = nil
        urgent = nil
        if CommandCenter.shared.scene === self {
            CommandCenter.shared.scene = nil
            CommandCenter.shared.channel?.invokeMethod("carplayDisconnected", arguments: nil)
        }
    }

    func refresh() {
        guard let display, let bridge = CommandCenter.shared.channel else { return }
        bridge.invokeMethod("templates", arguments: nil) { [weak self, weak display] result in
            guard let self, let display, self.display === display, CommandCenter.shared.scene === self,
                  let data = result as? [String:Any], let labels = data["labels"] as? [String],
                  labels.count == 3, let queue = data["queue"] as? [[String:String]] else { return }
            let urgentRows = queue.prefix(3).map { item in
                let row = CPListItem(text: item["title"], detailText: item["severity"])
                row.handler = { _, done in done(); bridge.invokeMethod("read", arguments: item["id"]) }
                return row
            }
            let sections = [CPListSection(items: urgentRows)]
            if self.urgent == nil { self.urgent = CPListTemplate(title: labels[2], sections: sections) }
            else { self.urgent?.updateSections(sections) }
            let triggers = labels.enumerated().map { index, text in
                let row = CPListItem(text: text, detailText: nil)
                row.handler = { [weak self] _, done in
                    done()
                    if index == 2, !urgentRows.isEmpty, let urgent = self?.urgent {
                        self?.display?.pushTemplate(urgent, animated: true, completion: nil)
                    } else { bridge.invokeMethod("trigger", arguments: index) }
                }
                return row
            }
            let revision = data["revision"] as? Int ?? -1
            var controls = [CPListItem]()
            for target in data["pauses"] as? [[String:String]] ?? [] {
                let row = CPListItem(text: target["title"], detailText: nil)
                row.handler = { _, done in
                    done()
                    bridge.invokeMethod("trustPause", arguments: ["revision": revision, "id": target["id"] ?? ""])
                }
                controls.append(row)
            }
            if let title = data["review"] as? String {
                let row = CPListItem(text: title, detailText: nil)
                row.handler = { _, done in
                    done()
                    bridge.invokeMethod("trustReview", arguments: ["revision": revision])
                }
                controls.insert(row, at: min(1, controls.count))
            }
            let main = [CPListSection(items: triggers + controls)]
            if let menu = self.menu { menu.updateSections(main) }
            else {
                let menu = CPListTemplate(title: "Command Center Mobile", sections: main)
                self.menu = menu
                self.display?.setRootTemplate(menu, animated: false, completion: nil)
            }
        }
    }
}

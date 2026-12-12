//
//  HabitoCallKit.swift
//  Habito Living: incoming calls through CallKit, woken by VoIP pushes.
//
//  Add this file to the Runner target of each app (resident, admin, guard),
//  then make the two small AppDelegate changes described in
//  docs/INCOMING_CALLS_SETUP.md (call `HabitoCallKit.shared.start()` and add
//  the CallkitIncomingAppDelegate conformance, which lives at the bottom of
//  this file).
//

import AVFAudio
import CallKit
import Flutter
import Foundation
import PushKit
import UIKit
import flutter_callkit_incoming
#if canImport(WebRTC)
import WebRTC
#endif

/// Same rules as `callUuidFor()` in incoming_call_info.dart, so the UUID CallKit
/// gets from a VoIP push matches the one the Dart code uses for the same call.
enum HabitoCallUUID {
    static func from(_ callId: String) -> String {
        let s = callId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let uuidPattern = "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"
        if s.range(of: uuidPattern, options: .regularExpression) != nil {
            return s
        }
        let hexDigits = Set("0123456789abcdef")
        var hex: String
        if !s.isEmpty && s.count <= 32 && s.allSatisfy({ hexDigits.contains($0) }) {
            hex = String(repeating: "0", count: 32 - s.count) + s
        } else {
            let bytes = Array(s.utf8)
            hex = ""
            for i in 0..<4 {
                var h: UInt32 = 0x811c9dc5 ^ (UInt32(i) &* 0x9e3779b9)
                for b in bytes {
                    h = (h ^ UInt32(b)) &* 0x01000193
                }
                hex += String(format: "%08x", h)
            }
        }
        let c = Array(hex)
        return "\(String(c[0..<8]))-\(String(c[8..<12]))-\(String(c[12..<16]))-\(String(c[16..<20]))-\(String(c[20..<32]))"
    }
}

/// Receives VoIP pushes and reports them to CallKit at once (iOS requires
/// every VoIP push to be reported as a call, or it stops delivering them).
final class HabitoCallKit: NSObject, PKPushRegistryDelegate {
    static let shared = HabitoCallKit()

    /// Same API host as `kApiBaseUrl` in packages/shared/lib/config.dart.
    /// Used only to decline a call natively when the app's Dart code is not
    /// running yet.
    static let apiBaseUrl =
        "https://habitolivingbackend-ayetfeh5gth9aaap.centralindia-01.azurewebsites.net/api/v1"

    private var registry: PKPushRegistry?

    /// Call from `application(_:didFinishLaunchingWithOptions:)`, after
    /// `GeneratedPluginRegistrant.register(with: self)`.
    func start() {
        guard registry == nil else { return }
        let r = PKPushRegistry(queue: DispatchQueue.main)
        r.delegate = self
        r.desiredPushTypes = [.voIP]
        registry = r
    }

    // MARK: PKPushRegistryDelegate

    func pushRegistry(
        _ registry: PKPushRegistry,
        didUpdate pushCredentials: PKPushCredentials,
        for type: PKPushType
    ) {
        let token = pushCredentials.token.map { String(format: "%02x", $0) }.joined()
        // The Dart side reads it (getDevicePushTokenVoIP) and registers it with
        // the backend as platform IOS_VOIP.
        SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP(token)
    }

    func pushRegistry(_ registry: PKPushRegistry, didInvalidatePushTokenFor type: PKPushType) {
        SwiftFlutterCallkitIncomingPlugin.sharedInstance?.setDevicePushTokenVoIP("")
    }

    func pushRegistry(
        _ registry: PKPushRegistry,
        didReceiveIncomingPushWith payload: PKPushPayload,
        for type: PKPushType,
        completion: @escaping () -> Void
    ) {
        guard type == .voIP,
              let plugin = SwiftFlutterCallkitIncomingPlugin.sharedInstance
        else {
            completion()
            return
        }
        let data = flutter_callkit_incoming.Data(args: Self.callArgs(payload.dictionaryPayload))
        plugin.showCallkitIncoming(data, fromPushKit: true) {
            completion()
        }
    }

    /// The VoIP push payload (see the backend guide) turned into the same
    /// CallKit settings the Dart code uses (NativeCallUi.paramsFor).
    static func callArgs(_ p: [AnyHashable: Any]) -> [String: Any?] {
        func str(_ key: String) -> String? {
            if let s = p[key] as? String, !s.isEmpty { return s }
            if let n = p[key] as? NSNumber { return n.stringValue }
            return nil
        }
        let callId = str("callId") ?? UUID().uuidString
        let callerName = str("callerName") ?? "Incoming call"
        let role = str("callerRole") ?? ""
        let label = str("callerLabel")
        let ringSeconds = min(max(Int(str("ringSeconds") ?? "") ?? 45, 5), 120)
        let handle: String
        switch role {
        case "RESIDENT": handle = label.map { "Flat \($0)" } ?? "Resident"
        case "GUARD": handle = label.map { "Security · \($0)" } ?? "Security guard"
        case "SOCIETY_ADMIN": handle = label ?? "Society admin"
        default: handle = label ?? "Habito Living call"
        }

        var extra: [String: Any] = [
            "callId": callId,
            "callerId": str("callerId") ?? "",
            "callerRole": role,
            "callerName": callerName,
            "ringSeconds": String(ringSeconds),
        ]
        if let label = label { extra["callerLabel"] = label }
        for key in ["callerAvatarFileId", "callerAvatarUrl", "callToken"] {
            if let value = str(key) { extra[key] = value }
        }

        return [
            "id": HabitoCallUUID.from(callId),
            "nameCaller": callerName,
            "appName": "Habito Living",
            "handle": handle,
            "type": 0,
            "duration": ringSeconds * 1000,
            "extra": extra,
            // The backend sends "Missed call" itself.
            "missedCallNotification": [
                "showNotification": false,
                "isShowCallback": false,
                "subtitle": "Missed voice call",
            ] as [String: Any],
            "callingNotification": [
                "showNotification": true,
                "isShowCallback": true,
                "subtitle": "Ongoing voice call",
                "callbackText": "Hang up",
            ] as [String: Any],
            "ios": [
                "handleType": "generic",
                "supportsVideo": false,
                "maximumCallGroups": 1,
                "maximumCallsPerCallGroup": 1,
                "audioSessionMode": "voiceChat",
                "audioSessionActive": true,
                "audioSessionPreferredSampleRate": 48000.0,
                "audioSessionPreferredIOBufferDuration": 0.005,
                "supportsDTMF": false,
                "supportsHolding": false,
                "supportsGrouping": false,
                "supportsUngrouping": false,
                "includesCallsInRecents": false,
                "ringtonePath": "system_ringtone_default",
            ] as [String: Any],
        ]
    }

    /// Declines on the server straight from native code
    /// (POST /api/v1/call-actions/:id/reject with the push's call token). The
    /// Dart code does this too when it is running; this covers a Decline tapped
    /// while the app was still starting.
    static func declineNatively(_ call: flutter_callkit_incoming.Call) {
        guard let extra = call.data.extra as? [String: Any],
              let callId = extra["callId"] as? String,
              let callToken = extra["callToken"] as? String,
              let url = URL(string: "\(apiBaseUrl)/call-actions/\(callId)/reject")
        else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(callToken, forHTTPHeaderField: "X-Call-Token")
        request.timeoutInterval = 10
        URLSession.shared.dataTask(with: request).resume()
    }
}

// MARK: - CallKit actions and the audio session (WebRTC)

extension AppDelegate: CallkitIncomingAppDelegate {
    func onAccept(_ call: flutter_callkit_incoming.Call, _ action: CXAnswerCallAction) {
        // The Dart CallService answers the call (ACTION_CALL_ACCEPT event).
        action.fulfill()
    }

    func onDecline(_ call: flutter_callkit_incoming.Call, _ action: CXEndCallAction) {
        HabitoCallKit.declineNatively(call)
        action.fulfill()
    }

    func onEnd(_ call: flutter_callkit_incoming.Call, _ action: CXEndCallAction) {
        action.fulfill()
    }

    func onTimeOut(_ call: flutter_callkit_incoming.Call) {}

    func didActivateAudioSession(_ audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidActivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = true
        #endif
    }

    func didDeactivateAudioSession(_ audioSession: AVAudioSession) {
        #if canImport(WebRTC)
        RTCAudioSession.sharedInstance().audioSessionDidDeactivate(audioSession)
        RTCAudioSession.sharedInstance().isAudioEnabled = false
        #endif
    }

    func providerDidReset() {}
}

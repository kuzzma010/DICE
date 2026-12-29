import Foundation
import Security

struct RoomInput: Codable {
    var code: String?
    var revision: Int?
    var indices: [Int]?
    var category: Category?
    var name: String?
    var rules: Rules?
    var capacity: Int?
}

protocol RoomService {
    func call(_ action: String, _ payload: RoomInput) async throws -> Room
}

struct RoomError: LocalizedError {
    var errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

actor SupabaseRooms: RoomService {
    private struct Request: Encodable {
        let action: String
        let payload: RoomInput
    }
    private var cachedKey: String?
    private let config: [String: String]
    private let urlSession: URLSession
    private let account: String
    init(config: [String: String]? = nil, urlSession: URLSession = .shared, account: String = "device") {
        self.urlSession = urlSession
        self.account = account
        self.config = config ?? Bundle.main.url(forResource: "Server", withExtension: "plist", subdirectory: "Connection")
            .flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? PropertyListDecoder().decode([String: String].self, from: $0) } ?? [:]
    }

    // The invite can fill an empty seat. Only this device's separate secret
    // can resume that seat. It is never written into a room snapshot or URL.
    private func deviceKey() throws -> String {
        if let cachedKey { return cachedKey }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "DICE.Guest." + (config["URL"] ?? ""),
            kSecAttrAccount as String: account
        ]
        var lookup = query
        lookup[kSecReturnData as String] = true
        var value: CFTypeRef?
        let result = SecItemCopyMatching(lookup as CFDictionary, &value)
        let bytes: Data
        if result == errSecItemNotFound {
            var random = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, 32, &random) == errSecSuccess else {
                throw RoomError("Не удалось создать гостевой ключ.")
            }
            bytes = Data(random)
            var item = query
            item[kSecValueData as String] = bytes
            item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else {
                throw RoomError("Не удалось сохранить доступ в Связке ключей.")
            }
        } else if result == errSecSuccess, let stored = value as? Data, stored.count == 32 {
            bytes = stored
        } else {
            throw RoomError("Разблокируйте устройство для доступа к комнате.")
        }
        let key = bytes.map { String(format: "%02x", $0) }.joined()
        cachedKey = key
        return key
    }

    private func post(_ path: String, body: Data) async throws -> Data {
        guard let host = config["URL"], let url = URL(string: host + "/" + path),
              url.scheme == "https", url.host?.hasSuffix(".supabase.co") == true,
              url.host?.lowercased() != "nntczgqazcwecrgbpwnl.supabase.co",
              let key = config["Key"], key.hasPrefix("sb_publishable_") else {
            throw RoomError("Онлайн-режим требует отдельного сервера. Добавьте настройки тестового проекта Supabase в Server.plist по инструкции в iOS/README.md.")
        }
        var request = URLRequest(url: url, timeoutInterval: 12)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(key, forHTTPHeaderField: "apikey")
        request.setValue(try deviceKey(), forHTTPHeaderField: "X-Dice-Device")
        let (data, response) = try await urlSession.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let reason = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["message"] as? String
            let messages = ["room_full": "Все места заняты.", "room_unavailable": "Проверьте код комнаты.",
                            "not_your_turn": "Сейчас ход другого игрока.", "stale_revision": "Ход уже изменился. Обновляем стол.",
                            "invalid_name": "Введите имя до 24 символов.", "waiting_for_players": "Ждём остальных игроков."]
            throw RoomError(messages[reason ?? ""] ?? "Сервер отклонил запрос (\(status)). Проверьте подключение и настройки комнаты.")
        }
        return data
    }

    func call(_ action: String, _ payload: RoomInput) async throws -> Room {
        let body = try JSONEncoder().encode(Request(action: action, payload: payload))
        let data = try await post("rest/v1/rpc/dice_guest", body: body)
        let room = try JSONDecoder().decode(Room.self, from: data)
        guard room.valid, payload.code == nil || payload.code == room.code else {
            throw RoomError("Сервер вернул некорректную комнату.")
        }
        return room
    }
}

import Foundation
import Supabase
import Testing
@testable import DailyCadence

struct AccountDeletionTests {
    private func user(identities: String) throws -> User {
        let json = """
        {"id":"7B2E1C5A-0000-4000-8000-000000000001","aud":"authenticated","app_metadata":{},"user_metadata":{},
         "created_at":"2026-12-31T00:00:00Z","updated_at":"2026-12-31T00:00:00Z","identities":\(identities)}
        """
        return try AuthClient.Configuration.jsonDecoder.decode(User.self, from: Data(json.utf8))
    }

    private func identity(_ provider: String, sub: String) -> String {
        """
        {"id":"\(sub)","identity_id":"7B2E1C5A-0000-4000-8000-000000000002","user_id":"7B2E1C5A-0000-4000-8000-000000000001",
         "provider":"\(provider)","identity_data":{"sub":"\(sub)"}}
        """
    }

    @Test func findsTheAppleSignInBesideOthers() throws {
        let both = try user(identities: "[\(identity("google", sub: "g")), \(identity("apple", sub: "001.abc"))]")
        #expect(AuthStore.appleUserID(of: both) == "001.abc")
        #expect(AuthStore.appleUserID(of: try user(identities: "[\(identity("google", sub: "g"))]")) == nil)
        #expect(AuthStore.appleUserID(of: try user(identities: "null")) == nil)
    }

    @Test func tellsTheAppleStepFromOtherFailures() {
        func says(_ body: String) -> Bool {
            AuthStore.saysAppleStillConnected(.httpError(code: 502, data: Data(body.utf8)))
        }
        #expect(says(#"{"error":"x","code":"apple_not_disconnected"}"#))
        #expect(!says(#"{"error":"deleting notes failed"}"#))
        #expect(!says("<html>"))
        #expect(!AuthStore.saysAppleStillConnected(.relayError))
    }
}

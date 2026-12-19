import Foundation
import Security
import XCTest
@testable import Runner

final class RunnerTests: XCTestCase {
  func testVaultReopensAndRejectsTampering() throws {
    let account = "test-" + UUID().uuidString
    defer {
      let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.vynbox.client.resource-vault",
        kSecAttrAccount as String: account
      ]
      SecItemDelete(query as CFDictionary)
    }
    let plain = Data("VynBox 本机资源库".utf8)
    let vault = ResourceVault(account: account)
    let sealed = try vault.transform(plain, seal: true)
    XCTAssertNotEqual(plain, sealed)
    XCTAssertNotEqual(try vault.transform(plain, seal: true), sealed)
    let reopened = ResourceVault(account: account)
    XCTAssertEqual(try reopened.transform(sealed, seal: false), plain)
    var corrupted = sealed
    corrupted[0] ^= 1
    XCTAssertThrowsError(try reopened.transform(corrupted, seal: false))
    XCTAssertThrowsError(try ResourceVault(account: UUID().uuidString).transform(sealed, seal: false))
  }
}

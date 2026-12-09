import XCTest
@testable import PumpSync

final class DeviceCopyTests: XCTestCase {
  func testIPhoneKeepsItsExistingWording() {
    XCTAssertEqual(DeviceCopy.signInStaysOnDevice(.iPhone),
                   "Your Tandem sign-in stays on this iPhone and is sent only to Tandem.")
    XCTAssertEqual(DeviceCopy.healthConfirmation(.iPhone),
                   "iPhone will ask you to confirm. You can change this later in the Health app.")
    XCTAssertTrue(DeviceCopy.accountKeychainNote(.iPhone).contains("this iPhone’s Keychain"))
  }

  func testIPadNamesTheIPadEverywhere() {
    let sentences = [
      DeviceCopy.signInStaysOnDevice(.iPad), DeviceCopy.healthConfirmation(.iPad),
      DeviceCopy.removalConfirmation(.iPad), DeviceCopy.reconnectSavedSignIn(.iPad),
      DeviceCopy.removalExplanation(.iPad), DeviceCopy.setupKeychainNote(.iPad),
      DeviceCopy.accountKeychainNote(.iPad)
    ]
    for sentence in sentences {
      XCTAssertFalse(sentence.contains("iPhone"), sentence)
      XCTAssertTrue(sentence.contains("iPad"), sentence)
    }
  }
}

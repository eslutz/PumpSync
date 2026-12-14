import XCTest
@testable import PumpSync

final class DeviceCopyTests: XCTestCase {
  func testIPhoneKeepsItsExistingWording() {
    XCTAssertEqual(DeviceCopy.healthConfirmation(.iPhone),
                   "iPhone will ask you to confirm. You can change this later in Apple Health.")
    XCTAssertTrue(DeviceCopy.accountKeychainNote(.iPhone).contains("This iPhone saves your email and password in Keychain"))
  }

  func testRegionalSignInDisclosureCoversBothServersAndStorage() {
    for device in [DeviceCopy.Device.iPhone, .iPad] {
      let disclosure = DeviceCopy.accountKeychainNote(device)
      XCTAssertTrue(disclosure.contains("email and password"))
      XCTAssertTrue(disclosure.contains("Tandem’s US and EU servers"))
      XCTAssertTrue(disclosure.contains("saves your email and password in Keychain"))
    }
  }

  func testIPadNamesTheIPadEverywhere() {
    let sentences = [
      DeviceCopy.healthConfirmation(.iPad),
      DeviceCopy.accountKeychainNote(.iPad)
    ]
    XCTAssertTrue(DeviceCopy.healthConfirmation(.iPad).contains("in Apple Health"))
    for sentence in sentences {
      XCTAssertFalse(sentence.contains("iPhone"), sentence)
      XCTAssertTrue(sentence.contains("iPad"), sentence)
    }
  }
}

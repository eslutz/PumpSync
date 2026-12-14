import XCTest
@testable import PumpSync

final class JSONCodecTests: XCTestCase {
  @MainActor
  func testSignInAndPumpValuesStayOutOfDescriptionsDumpsAndGenericEncoders() throws {
    let marker = UUID().uuidString
    let credentials = TandemCredentials(username: marker, password: marker, region: "us")
    let draft = TandemAccountDraft()
    draft.username = marker
    draft.password = marker
    let request = TandemSyncRequest(tandem: credentials, minDate: nil, maxDate: nil, timeZoneIdentifier: "UTC")
    let payload = Data(#"{"pumperId":"42"}"#.utf8).base64EncodedString().replacingOccurrences(of: "=", with: "")
    let body = try JSONEncoder().encode(["access_token": marker, "id_token": "fixture.\(payload).fixture"])
    let session = try TandemReportAuthorization(response: body, clientID: "fixture", now: .now)
    let source = SourceDTO(deviceId: marker, eventIds: [marker])
    let sample = SampleDTO(externalId: marker, type: "fixture", value: 1, unit: "fixture", startAt: .now,
                           endAt: .now, metadata: ["id": marker], source: source)
    let response = TandemSyncResponse(samples: [sample], effectiveMinDate: .now, effectiveMaxDate: .now,
                                      dataSourceMode: .syntheticDemo)

    let values: [Any] = [credentials, draft, request, session, source, sample, response]
    for value in values {
      let name = String(describing: type(of: value))
      XCTAssertEqual(String(describing: value), "\(name)([redacted])")
      XCTAssertEqual(String(reflecting: value), "\(name)([redacted])")
      var output = ""
      dump(value, to: &output)
      XCTAssertFalse(output.contains(marker), name)
      XCTAssertTrue(Mirror(reflecting: value).children.isEmpty, name)
      XCTAssertFalse(value is any Encodable, name)
    }
  }

  func testDecodesFractionalSecondDates() throws {
    let data = Data("""
    {
      "samples": [
        {
          "externalId": "sample-1",
          "type": "insulin.bolus",
          "value": 1.25,
          "unit": "IU",
          "startAt": "2026-06-17T12:00:00.123Z",
          "endAt": "2026-06-17T12:01:00.123Z",
          "metadata": {},
          "source": {
            "deviceId": "pump-1",
            "eventIds": ["3"]
          }
        }
      ],
      "effectiveMinDate": "2026-06-16T12:00:00Z",
      "effectiveMaxDate": "2026-06-17T12:01:00.123Z"
    }
    """.utf8)

    let response = try JSONCodec.decoder.decode(TandemSyncResponse.self, from: data)

    XCTAssertEqual(response.samples.count, 1)
    XCTAssertEqual(response.samples[0].type, "insulin.bolus")
  }

  func testDecodesNumericMetadataAndEventIdsAsStrings() throws {
    let data = Data("""
    {
      "samples": [
        {
          "externalId": 987654,
          "type": "insulin.basal",
          "value": 0.25,
          "unit": 1,
          "startAt": "2026-06-17T12:00:00Z",
          "endAt": "2026-06-17T12:05:00Z",
          "metadata": {
            "rateIUPerHour": 0.5,
            "sourceKind": "basal"
          },
          "source": {
            "deviceId": 12345,
            "eventIds": [456, "789"]
          }
        }
      ],
      "effectiveMinDate": "2026-06-17T12:00:00Z",
      "effectiveMaxDate": "2026-06-17T12:05:00Z"
    }
    """.utf8)

    let response = try JSONCodec.decoder.decode(TandemSyncResponse.self, from: data)

    XCTAssertEqual(response.samples[0].externalId, "987654")
    XCTAssertEqual(response.samples[0].unit, "1")
    XCTAssertEqual(response.samples[0].metadata["rateIUPerHour"], "0.5")
    XCTAssertEqual(response.samples[0].source.deviceId, "12345")
    XCTAssertEqual(response.samples[0].source.eventIds, ["456", "789"])
  }
}

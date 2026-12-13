import Foundation

/// All dates in pump reports are wall-clock times. Keep source ticks as integers:
/// a Double cannot represent every 100 ns tick used in the legacy basal sample ID.
private struct PumpTimestamp {
    let ticks: Int64
    let date: Date

    init?(_ input: String, zone: TimeZone) {
        let input = input.utf8.count == 10 ? input + "T00:00:00" : input
        guard (19...33).contains(input.utf8.count), input.count >= 19 else { return nil }
        let base = input.prefix(19).replacingOccurrences(of: " ", with: "T")
        let suffix = input.dropFirst(19)
        var fraction = Substring()
        var zoneSuffix = suffix
        if suffix.first == "." {
            fraction = suffix.dropFirst().prefix { $0.isASCII && $0.isNumber }
            guard (1...7).contains(fraction.count) else { return nil }
            zoneSuffix = suffix.dropFirst(fraction.count + 1)
        }
        let hasOffset = !zoneSuffix.isEmpty && zoneSuffix != "Z"
        guard let wall = JSONCodec.wholeSeconds(base, offset: zoneSuffix),
              let fractionTicks = Int64(fraction + String(repeating: "0", count: 7 - fraction.count)) else { return nil }
        // Pump-local dates use the request zone. A numeric offset, when present,
        // was already applied by the ISO parser. Never apply the device offset twice.
        let seconds = Int64(wall.timeIntervalSince1970.rounded()) - Int64(hasOffset ? 0 : Self.wallOffset(wall, in: zone))
        ticks = (62_135_596_800 + seconds) * 10_000_000 + fractionTicks
        // Preserve the millisecond timestamps used for existing Health samples.
        date = Date(timeIntervalSince1970: Double(seconds) + Double(fractionTicks / 10_000) / 1000)
    }

    private static func wallOffset(_ wall: Date, in zone: TimeZone) -> Int {
        // Resolve offsets on either side of a transition, using the standard time
        // offset for both repeated and nonexistent local wall-clock values.
        let before = wall.addingTimeInterval(-86400)
        let after = wall.addingTimeInterval(86400)
        let beforeOffset = zone.secondsFromGMT(for: before)
        let afterOffset = zone.secondsFromGMT(for: after)
        var offset = beforeOffset
        if beforeOffset != afterOffset {
            let matches = [beforeOffset, afterOffset].filter {
                zone.secondsFromGMT(for: wall.addingTimeInterval(-Double($0))) == $0
            }
            offset = matches.count == 1 ? matches[0] : (zone.isDaylightSavingTime(for: before) ? afterOffset : beforeOffset)
        }
        return offset
    }
}

enum TandemPumpReports {
    private struct PumpList: Decodable { let pumps: [Pump] }

    private struct Pump: Decodable {
        let assignmentId: String?
        let maxDateOfEvents: String?
        let lastUploadDate: String?

        enum Keys: CodingKey { case assignmentId, maxDateOfEvents, lastUploadDate }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            if let id = try? values.decode(Int64.self, forKey: .assignmentId) {
                assignmentId = String(id)
            } else {
                assignmentId = try values.decodeIfPresent(String.self, forKey: .assignmentId)
            }
            maxDateOfEvents = try values.decodeIfPresent(String.self, forKey: .maxDateOfEvents)
            lastUploadDate = try values.decodeIfPresent(String.self, forKey: .lastUploadDate)
        }
    }

    static func selectedPump(_ data: Data, zone: TimeZone) throws -> String {
        let devices = try JSONDecoder().decode(PumpList.self, from: data).pumps
        var mostRecent = Set<String>()
        var latest = Int64.min
        var latestUnidentified: Int64?
        var unranked = Set<String?>()
        for pump in devices {
            let activity = pump.maxDateOfEvents.flatMap { PumpTimestamp($0, zone: zone)?.ticks }
                ?? pump.lastUploadDate.flatMap { PumpTimestamp($0, zone: zone)?.ticks }
            let id = pump.assignmentId.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
            // An unused pump need not have activity. A supplied but unreadable
            // date cannot establish that a different pump was used earlier.
            if activity == nil, [pump.maxDateOfEvents, pump.lastUploadDate].contains(where: {
                $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            }) {
                unranked.insert(id)
            }
            guard let id else {
                if let activity { latestUnidentified = max(latestUnidentified ?? .min, activity) }
                continue
            }
            let timestamp = activity ?? .min
            guard timestamp >= latest else { continue }
            if timestamp > latest {
                latest = timestamp
                mostRecent.removeAll(keepingCapacity: true)
            }
            mostRecent.insert(id)
        }
        // Never fall back to an earlier pump just because the most recent
        // activity has no usable assignment. A clearly older row is harmless.
        if let latestUnidentified, latestUnidentified >= latest { throw DirectTandemError.ambiguousPump }
        // An array position cannot distinguish two equally recent assignments.
        // A later entry can still resolve an earlier tie, so check only at the end.
        guard let selected = mostRecent.first else { throw DirectTandemError.noPump }
        guard mostRecent.count == 1, unranked.allSatisfy({ $0 == selected }) else {
            throw DirectTandemError.ambiguousPump
        }
        return selected
    }

    private struct Report: Decodable { let events: [ReportRow] }

    // Keep whatever boundary can be established for a damaged row. A
    // recognizable code in a string can flag uncertainty, never authorize a write.
    private enum ReportRow: Decodable {
        case event(Event)
        case incomplete(code: Int, time: String?, bolusId: Int64?)
        case unusable

        init(from decoder: Decoder) {
            if let event = try? Event(from: decoder) {
                self = .event(event)
                return
            }
            guard let values = try? decoder.container(keyedBy: Event.Keys.self),
                  let code = (try? values.decode(Int32.self, forKey: .eventCode))
                    ?? (try? values.decode(String.self, forKey: .eventCode)).flatMap({ Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) })
            else {
                self = .unusable
                return
            }
            let fields = try? values.nestedContainer(keyedBy: Properties.Keys.self, forKey: .eventProperties)
            self = .incomplete(code: Int(code), time: try? values.decode(String.self, forKey: .pumpDateTime),
                               bolusId: try? fields?.decode(Int64.self, forKey: .bolusId))
        }
    }

    private struct Event: Decodable {
        let eventCode: Int
        let sequenceGroup: Int?
        let sequenceNumber: Int64
        let pumpDateTime: String
        let eventProperties: Properties
        enum Keys: CodingKey { case eventCode, sequenceGroup, sequenceNumber, pumpDateTime, eventProperties }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: Keys.self)
            eventCode = Int(try values.decode(Int32.self, forKey: .eventCode))
            sequenceNumber = try values.decode(Int64.self, forKey: .sequenceNumber)
            sequenceGroup = try values.decodeIfPresent(Int32.self, forKey: .sequenceGroup).map(Int.init)
            pumpDateTime = try values.decode(String.self, forKey: .pumpDateTime)
            let fields = try values.nestedContainer(keyedBy: Properties.Keys.self, forKey: .eventProperties)
            eventProperties = try Properties(fields, code: eventCode)
            if let change = basalChange {
                guard let rate = change.rate, rate >= 0 else { throw DirectTandemError.invalidResponse }
            }
        }

        var basalChange: (rate: Decimal?, kind: String)? {
            switch eventCode {
            case 3: (eventProperties.commandedBasalRate, "BasalRateChange")
            case 279: (eventProperties.commandedRate.map { $0 / 1000 }, "BasalDelivery")
            default: nil
            }
        }

        var sourceID: String { "\(eventCode)-\(sequenceGroup ?? 0)-\(sequenceNumber)" }
    }

    private struct Properties: Equatable {
        let bolusId: Int64?
        let carbAmount: Decimal?
        let insulinDelivered: Decimal?
        let completionStatus: Int?
        let commandedBasalRate: Decimal?
        let commandedRate: Decimal?

        enum Keys: CodingKey { case bolusId, carbAmount, insulinDelivered, completionStatus, commandedBasalRate, commandedRate }
        init(_ values: KeyedDecodingContainer<Keys>, code: Int) throws {
            bolusId = try? values.decode(Int64.self, forKey: .bolusId)
            insulinDelivered = try? values.decode(Decimal.self, forKey: .insulinDelivered)
            if code == 64 {
                // Optional in an insulin-only request. A malformed value is
                // different from an omitted amount or an explicit zero.
                carbAmount = try values.decodeIfPresent(Decimal.self, forKey: .carbAmount)
                guard bolusId != nil, (carbAmount ?? 0) >= 0 else { throw DirectTandemError.invalidResponse }
            } else {
                carbAmount = try? values.decode(Decimal.self, forKey: .carbAmount)
            }
            if code == 20 || code == 21 {
                guard bolusId != nil, let insulinDelivered, insulinDelivered >= 0 else { throw DirectTandemError.invalidResponse }
            }
            completionStatus = (try? values.decode(Int32.self, forKey: .completionStatus)).map(Int.init)
            commandedBasalRate = try? values.decode(Decimal.self, forKey: .commandedBasalRate)
            commandedRate = try? values.decode(Decimal.self, forKey: .commandedRate)
        }
    }

    private struct StampedSample {
        let startTicks: Int64
        let sample: SampleDTO
    }

    private struct Point {
        let event: Event
        let timestamp: PumpTimestamp

        var carbohydrates: Decimal? {
            guard let value = event.eventProperties.carbAmount, value > 0 else { return nil }
            return value
        }

        func sample(pump: String, prefix: String, type: String, value: Decimal, unit: String, metadata: [String: String]) -> StampedSample {
            let sample = SampleDTO(externalId: prefix + "-" + event.sourceID, type: type, value: value, unit: unit,
                      startAt: timestamp.date, endAt: timestamp.date, metadata: metadata,
                      source: .init(deviceId: pump, eventIds: [event.sourceID]))
            return .init(startTicks: timestamp.ticks, sample: sample)
        }
    }

    private struct SequenceKey: Hashable { let group: Int; let number: Int64 }

    private struct Timeline {
        var points: [Point] = []
        var unknownBasalChanges: [Int64] = []
        var hasUnplacedChange = false
        var incompleteRequests = IncompleteRequests()

        mutating func recordIssue(code: Int, time: PumpTimestamp?, id: Int64?, window: ClosedRange<Int64>) throws {
            switch code {
            case 3, 279:
                if let time { unknownBasalChanges.append(time.ticks) }
                else { hasUnplacedChange = true }
            case 20, 21:
                // A damaged completion cannot disappear behind other valid rows.
                guard let time, !window.contains(time.ticks) else { throw DirectTandemError.invalidResponse }
            case 64:
                if let time {
                    if window.contains(time.ticks) { incompleteRequests.dated.append((time.ticks, id)) }
                } else {
                    incompleteRequests.unplaced.insert(id)
                }
            default:
                break
            }
        }
    }

    // A malformed request can supersede a prior one with the same bolus ID.
    // An unreadable ID might match any completion. Walk both lists in time
    // order so a later, valid request can supersede a known earlier issue.
    private struct IncompleteRequests {
        var unplaced = Set<Int64?>()
        var dated: [(ticks: Int64, id: Int64?)] = []
        private var latest = [Int64?: Int64]()

        mutating func validate(id: Int64, since start: Int64, through end: Int64) throws {
            while let issue = dated.last, issue.ticks <= end {
                latest[issue.id] = issue.ticks
                dated.removeLast()
            }
            if couldMatch(id, since: start) || couldMatch(nil, since: start) {
                throw DirectTandemError.invalidResponse
            }
        }

        private func couldMatch(_ id: Int64?, since start: Int64) -> Bool {
            if unplaced.contains(id) { return true }
            guard let time = latest[id] else { return false }
            return time >= start
        }
    }

    private static func timeline(_ events: [ReportRow], zone: TimeZone, window: ClosedRange<Int64>) throws -> Timeline {
        var indices = [SequenceKey: Int]()
        var result = Timeline()
        for row in events {
            try Task.checkCancellation()
            if case let .incomplete(code, time, id) = row {
                try result.recordIssue(code: code, time: time.flatMap { PumpTimestamp($0, zone: zone) }, id: id, window: window)
                continue
            }
            guard case .event(let event) = row else { continue }
            guard let stamp = PumpTimestamp(event.pumpDateTime, zone: zone) else {
                try result.recordIssue(code: event.eventCode, time: nil, id: event.eventProperties.bolusId, window: window)
                continue
            }
            let key = SequenceKey(group: event.sequenceGroup ?? 0, number: event.sequenceNumber)
            if let index = indices[key] {
                // Provider repeats are normal. Conflicting doses or timestamps
                // for one sequence must not depend on response ordering.
                let previous = result.points[index]
                guard previous.timestamp.ticks == stamp.ticks, previous.event.eventCode == event.eventCode,
                      previous.event.eventProperties == event.eventProperties else {
                    throw DirectTandemError.invalidResponse
                }
                continue
            }
            indices[key] = result.points.count
            result.points.append(Point(event: event, timestamp: stamp))
        }
        guard events.isEmpty || !result.points.isEmpty else { throw DirectTandemError.invalidResponse }
        result.points.sort {
            if $0.timestamp.ticks != $1.timestamp.ticks { return $0.timestamp.ticks < $1.timestamp.ticks }
            // Requests must be visible to completions at the same instant.
            if ($0.event.eventCode == 64) != ($1.event.eventCode == 64) { return $0.event.eventCode == 64 }
            return $0.event.sourceID < $1.event.sourceID
        }
        return result
    }

    static func samples(_ data: Data, pump: String, zone: TimeZone, window: ClosedRange<Date>) throws -> [SampleDTO] {
        let events = try JSONDecoder().decode(Report.self, from: data).events
        let tickWindow = utcTicks(window.lowerBound)...utcTicks(window.upperBound)
        let timeline = try timeline(events, zone: zone, window: tickWindow)
        var samples = try basalSamples(in: timeline, pump: pump, window: tickWindow)
        samples += try bolusSamples(in: timeline, pump: pump, window: tickWindow)
        return samples.sorted {
            $0.startTicks == $1.startTicks ? $0.sample.externalId < $1.sample.externalId : $0.startTicks < $1.startTicks
        }.map(\.sample)
    }

    private static func bolusSamples(in timeline: Timeline, pump: String,
                                     window: ClosedRange<Int64>) throws -> [StampedSample] {
        var samples: [StampedSample] = []
        var incomplete = timeline.incompleteRequests
        incomplete.dated.sort { $0.ticks > $1.ticks }
        var requests = [Int64: (point: Point, conflictingAmount: Bool)]()
        var linked = Set<String>()
        for point in timeline.points where window.contains(point.timestamp.ticks) {
            try Task.checkCancellation()
            let properties = point.event.eventProperties
            guard let id = properties.bolusId else { continue }
            if point.event.eventCode == 64 {
                // Preserve the first source ID for equivalent repeats. A new
                // timestamp supersedes a tie before a later delivery uses it.
                if let prior = requests[id], prior.point.timestamp.ticks == point.timestamp.ticks {
                    if prior.point.carbohydrates != point.carbohydrates { requests[id]?.conflictingAmount = true }
                } else {
                    requests[id] = (point, false)
                }
                continue
            }
            guard point.event.eventCode == 20 || point.event.eventCode == 21,
                  let delivered = properties.insulinDelivered, delivered >= 0 else { continue }
            let latestRequest = requests[id]?.point.timestamp.ticks ?? window.lowerBound
            try incomplete.validate(id: id, since: latestRequest, through: point.timestamp.ticks)
            if delivered > 0 {
                samples.append(point.sample(pump: pump, prefix: "tandem-bolus-\(id)", type: "insulin.bolus", value: delivered,
                                            unit: "IU", metadata: ["deliveryReason": "bolus", "bolusId": String(id),
                                            "completionStatusRaw": String(properties.completionStatus ?? 0),
                                            "isExtended": point.event.eventCode == 21 ? "True" : "False"]))
            }
            guard let match = requests[id] else { continue }
            guard !match.conflictingAmount else { throw DirectTandemError.invalidResponse }
            let request = match.point
            if let carbs = request.carbohydrates, linked.insert(request.event.sourceID).inserted {
                samples.append(request.sample(pump: pump, prefix: "tandem-carb-\(id)", type: "nutrition.carbohydrates",
                                              value: carbs, unit: "g", metadata: ["bolusId": String(id)]))
            }
        }
        return samples
    }

    private static func utcTicks(_ date: Date) -> Int64 {
        let seconds = date.timeIntervalSinceReferenceDate
        let whole = floor(seconds)
        // Keep the integer epoch separate to preserve the representable
        // subsecond precision of Foundation dates near the 2001 reference date.
        return 631_139_040_000_000_000 + Int64(whole) * 10_000_000 + Int64(((seconds - whole) * 10_000_000).rounded())
    }

    private struct BasalChange {
        let point: Point
        let rate: Decimal
        let kind: String
        let conflictingRate: Bool
    }

    private static func basalChanges(in points: [Point]) throws -> [BasalChange] {
        var changes: [BasalChange] = []
        for point in points {
            try Task.checkCancellation()
            guard let change = point.event.basalChange, let rate = change.rate else { continue }
            var conflict = false
            if let previous = changes.last, previous.point.timestamp.ticks == point.timestamp.ticks {
                // The final source ID at a tie preserves existing sample IDs.
                // It cannot decide which of two different rates was active.
                conflict = previous.conflictingRate || previous.rate != rate
                changes.removeLast()
            }
            changes.append(BasalChange(point: point, rate: rate, kind: change.kind, conflictingRate: conflict))
        }
        return changes
    }

    private static func basalSamples(in timeline: Timeline, pump: String,
                                     window: ClosedRange<Int64>) throws -> [StampedSample] {
        let basal = try basalChanges(in: timeline.points)
        var unknown = timeline.unknownBasalChanges.sorted()[...]
        var result: [StampedSample] = []
        for (start, next) in zip(basal, basal.dropFirst()) {
            try Task.checkCancellation()
            let begin = start.point.timestamp
            let end = next.point.timestamp
            // A report covers entire local days. Only completed intervals are
            // eligible, including a full interval crossing the lower boundary.
            guard end.ticks > begin.ticks, end.ticks > window.lowerBound, end.ticks <= window.upperBound else { continue }
            // A change with no usable timestamp could be inside any interval.
            // Ambiguity at an end still allows the preceding known rate to end.
            guard !timeline.hasUnplacedChange, !start.conflictingRate else { throw DirectTandemError.invalidResponse }
            // Do not bridge an unreadable change, including one that predates
            // the lower bound of a straddling interval. Fail before any writes
            // so the next attempt can retry the same window.
            unknown = unknown.drop { $0 < begin.ticks }
            if let change = unknown.first, change <= end.ticks { throw DirectTandemError.invalidResponse }
            // Round the duration in hours to 15 significant digits as a Decimal
            // before multiplying, so amounts match the golden fixture.
            let hours = Double(end.ticks - begin.ticks) / 36_000_000_000
            guard let decimalHours = Decimal(string: String(format: "%.15g", hours), locale: Locale(identifier: "en_US_POSIX")) else {
                throw DirectTandemError.invalidResponse
            }
            var delivered = start.rate * decimalHours
            var rounded = Decimal()
            NSDecimalRound(&rounded, &delivered, 6, .plain)
            guard rounded > 0 else { continue }
            var rate = start.rate
            var roundedRate = Decimal()
            NSDecimalRound(&roundedRate, &rate, 6, .plain)
            let source = start.point.event.sourceID
            let sample = SampleDTO(externalId: "tandem-basal-\(source)-\(begin.ticks)-\(end.ticks)", type: "insulin.basal",
                                value: rounded, unit: "IU", startAt: begin.date, endAt: end.date,
                                metadata: ["deliveryReason": "basal", "rateIUPerHour": NSDecimalNumber(decimal: roundedRate).stringValue,
                                           "sourceKind": start.kind], source: .init(deviceId: pump, eventIds: [source]))
            result.append(.init(startTicks: begin.ticks, sample: sample))
        }
        return result
    }
}

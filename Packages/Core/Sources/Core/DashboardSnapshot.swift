import Foundation

public struct DashboardGroups: Equatable, Sendable {
    public struct StationGroup: Identifiable, Equatable, Sendable {
        public var id: String {
            stationLabel
        }

        public var stationLabel: String
        public var parcels: [Parcel]

        public init(stationLabel: String, parcels: [Parcel]) {
            self.stationLabel = stationLabel
            self.parcels = parcels
        }
    }

    public struct ChannelSection: Identifiable, Equatable, Sendable {
        public var id: PickupChannel {
            channel
        }

        public var channel: PickupChannel
        public var parcels: [Parcel]

        public init(channel: PickupChannel, parcels: [Parcel]) {
            self.channel = channel
            self.parcels = parcels
        }
    }

    public var stationGroups: [StationGroup]
    public var channelSections: [ChannelSection]
    public var outbound: [Parcel]
    public var awaitingCode: [Parcel]
    public var pickedUp: [Parcel]

    public init(
        stationGroups: [StationGroup] = [],
        channelSections: [ChannelSection] = [],
        outbound: [Parcel] = [],
        awaitingCode: [Parcel] = [],
        pickedUp: [Parcel] = []
    ) {
        self.stationGroups = stationGroups
        self.channelSections = channelSections
        self.outbound = outbound
        self.awaitingCode = awaitingCode
        self.pickedUp = pickedUp
    }

    public init(parcels: [Parcel]) {
        var byStationName: [String: [Parcel]] = [:]
        var byChannel: [PickupChannel: [Parcel]] = [:]
        var outboundParcels: [Parcel] = []
        var trackingOnly: [Parcel] = []
        var completed: [Parcel] = []

        for parcel in parcels {
            if parcel.isPickedUp {
                completed.append(parcel)
            } else if parcel.isTrackingOnly {
                trackingOnly.append(parcel)
            } else if parcel.hasPickupCode {
                if parcel.direction == .outbound {
                    outboundParcels.append(parcel)
                } else if parcel.channel == .station {
                    let trimmedStation = parcel.stationLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmedStation.isEmpty {
                        byChannel[.station, default: []].append(parcel)
                    } else {
                        byStationName[trimmedStation, default: []].append(parcel)
                    }
                } else {
                    byChannel[parcel.channel, default: []].append(parcel)
                }
            }
        }

        stationGroups = byStationName.map { label, items in
            StationGroup(
                stationLabel: label,
                parcels: items.sorted(by: Self.pendingSort)
            )
        }
        .sorted { lhs, rhs in
            let lhsDate = lhs.parcels.first?.createdAt ?? .distantPast
            let rhsDate = rhs.parcels.first?.createdAt ?? .distantPast
            if lhsDate != rhsDate {
                return lhsDate > rhsDate
            }
            return lhs.stationLabel < rhs.stationLabel
        }

        channelSections = PickupChannel.allCases.compactMap { channel in
            guard let items = byChannel[channel], !items.isEmpty else { return nil }
            return ChannelSection(
                channel: channel,
                parcels: items.sorted(by: Self.pendingSort)
            )
        }
        outbound = outboundParcels.sorted(by: Self.pendingSort)
        awaitingCode = trackingOnly.sorted(by: Self.pendingSort)
        pickedUp = completed.sorted(by: Self.pickedUpSort)
    }

    public var pendingCount: Int {
        stationGroups.reduce(0) { $0 + $1.parcels.count }
            + channelSections.reduce(0) { $0 + $1.parcels.count }
            + outbound.count
            + awaitingCode.count
    }

    public var hasPendingParcels: Bool {
        pendingCount > 0
    }

    public var hasPickedUpParcels: Bool {
        !pickedUp.isEmpty
    }
}

private extension DashboardGroups {
    static func pendingSort(_ lhs: Parcel, _ rhs: Parcel) -> Bool {
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }

    static func pickedUpSort(_ lhs: Parcel, _ rhs: Parcel) -> Bool {
        let lhsDate = lhs.pickedUpAt ?? .distantPast
        let rhsDate = rhs.pickedUpAt ?? .distantPast
        if lhsDate != rhsDate {
            return lhsDate > rhsDate
        }
        if lhs.createdAt != rhs.createdAt {
            return lhs.createdAt > rhs.createdAt
        }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}

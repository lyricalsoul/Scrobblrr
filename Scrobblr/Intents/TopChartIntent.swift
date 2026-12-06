//
//  TopChartIntent.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import AppIntents

enum TopChartKind: String, AppEnum {
    case artists, albums, tracks

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Chart"
    static let caseDisplayRepresentations: [TopChartKind: DisplayRepresentation] = [
        .artists: "artists",
        .albums: "albums",
        .tracks: "songs",
    ]

    var chartType: ChartType {
        switch self {
        case .artists: .artist
        case .albums: .album
        case .tracks: .track
        }
    }
}

enum ChartPeriod: String, AppEnum {
    case week, month, threeMonths, sixMonths, year, allTime

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Period"
    static let caseDisplayRepresentations: [ChartPeriod: DisplayRepresentation] = [
        .week: "this week",
        .month: "this month",
        .threeMonths: "in the last 3 months",
        .sixMonths: "in the last 6 months",
        .year: DisplayRepresentation(title: "in the last 12 months", synonyms: ["this year", "this past year"]),
        .allTime: "of all time",
    ]

    var lastFM: LastFMPeriod {
        switch self {
        case .week: .week
        case .month: .month
        case .threeMonths: .threeMonths
        case .sixMonths: .sixMonths
        case .year: .twelveMonths
        case .allTime: .allTime
        }
    }
}

struct TopChartIntent: AppIntent {
    static let title: LocalizedStringResource = "Top Charts"
    static let description = IntentDescription("Tells you what you've listened to the most on Last.fm.")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "Chart", default: .artists) var kind: TopChartKind
    @Parameter(title: "Period", default: .week) var period: ChartPeriod

    @Dependency private var manager: ScrobblerManager

    init() {}

    init(kind: TopChartKind) {
        self.kind = kind
    }

    static var parameterSummary: some ParameterSummary {
        Summary("Top \(\.$kind) \(\.$period)")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let username = manager.lastFM.username else { throw IntentFailure.signedOut }
        let items = try await Epistolares().topChart(kind.chartType, username: username, period: period.lastFM, limit: 3)
        guard !items.isEmpty else { return .result(dialog: "You haven't scrobbled anything \(period.localizedStringResource).") }
        return .result(dialog: "Your top \(kind.localizedStringResource) \(period.localizedStringResource) are \(Self.spoken(items)).")
    }

    static func spoken(_ items: [ChartItem]) -> String {
        items.map { item in
            let name = item.artist.map { "\(item.name) by \($0)" } ?? item.name
            return "\(name) with \(item.playCount) \(item.playCount == 1 ? "play" : "plays")"
        }.formatted(.list(type: .and))
    }
}

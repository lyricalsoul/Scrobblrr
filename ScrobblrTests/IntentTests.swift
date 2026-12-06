//
//  IntentTests.swift
//  Scroblrr
//
//  Created by Renan Martins on 12/5/26.
//

import Testing
import Foundation
@testable import Scrobblr

@Suite struct IntentTests {
    static func item(_ name: String, by artist: String? = nil, _ plays: Int) -> ChartItem {
        ChartItem(id: nil, name: name, artist: artist, cover: nil, playCount: plays)
    }

    @Test func artistsReadAsAList() {
        let spoken = TopChartIntent.spoken([Self.item("Mefjus", 120), Self.item("Bicep", 1), Self.item("Fauxliage", 40)])
        #expect(spoken == "Mefjus with 120 plays, Bicep with 1 play, and Fauxliage with 40 plays")
    }

    @Test func albumsAndTracksNameTheirArtist() {
        let spoken = TopChartIntent.spoken([Self.item("Mezzanine", by: "Massive Attack", 30)])
        #expect(spoken == "Mezzanine by Massive Attack with 30 plays")
    }

    @Test(arguments: TopChartKind.allCases) func everyKindHasALabelAndType(_ kind: TopChartKind) {
        #expect(TopChartKind.caseDisplayRepresentations[kind] != nil)
        #expect(!kind.chartType.rawValue.isEmpty)
    }

    @Test(arguments: ChartPeriod.allCases) func everyPeriodMapsToLastFM(_ period: ChartPeriod) {
        #expect(ChartPeriod.caseDisplayRepresentations[period] != nil)
        #expect(!period.lastFM.apiValue.isEmpty)
    }

    @Test func rawValuesStayStable() {
        #expect(ChartPeriod.allCases.map(\.rawValue) == ["week", "month", "threeMonths", "sixMonths", "year", "allTime"])
        #expect(TopChartKind.allCases.map(\.rawValue) == ["artists", "albums", "tracks"])
    }
}

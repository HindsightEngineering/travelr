//
//  TravelrWidgetBundle.swift
//  TravelrWidget
//
//  Created by Kyle Hamilton on 11/6/26.
//

import WidgetKit
import SwiftUI

@main
struct TravelrWidgetBundle: WidgetBundle {
    var body: some Widget {
        TravelrWidget()
        AddTripIdeaControl()
        // Trip planner widgets (from We Should Go). They read the snapshot the
        // app writes to the shared App Group container.
        CountdownWidget()
        TodayPlanWidget()
        PackingWidget()
        TravelStatsWidget()
        DriveLiveActivityWidget()
    }
}

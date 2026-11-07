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
    }
}

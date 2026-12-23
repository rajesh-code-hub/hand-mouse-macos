//
//  HandMouseApp.swift
//  HandMouse
//

import SwiftUI

@main
struct HandMouseApp: App {
    @StateObject private var tracker = HandTracker()

    var body: some Scene {
        WindowGroup("Hand Mouse") {
            ContentView()
                .environmentObject(tracker)
        }
        .windowResizability(.contentSize)
    }
}

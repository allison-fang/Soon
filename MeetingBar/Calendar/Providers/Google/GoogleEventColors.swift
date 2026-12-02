//
//  GoogleEventColors.swift
//  MeetingBar
//

import AppKit

/// The colors Google Calendar shows for an event's `colorId`. The API's
/// `colors` endpoint still returns the older, paler palette for these ids.
enum GoogleEventColors {
    static let hexByColorID: [String: String] = [
        "1": "#7986CB", // Lavender
        "2": "#33B679", // Sage
        "3": "#8E24AA", // Grape
        "4": "#E67C73", // Flamingo
        "5": "#F6BF26", // Banana
        "6": "#F4511E", // Tangerine
        "7": "#039BE5", // Peacock
        "8": "#616161", // Graphite
        "9": "#3F51B5", // Blueberry
        "10": "#0B8043", // Basil
        "11": "#D50000" // Tomato
    ]

    static func color(forColorID colorID: String?) -> NSColor? {
        colorID.flatMap { hexByColorID[$0] }.map { hexStringToUIColor(hex: $0) }
    }
}

//
//  MBCalendar.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 09.04.2022.
//  Copyright © 2022 Andrii Leitsius. All rights reserved.
//

import AppKit

public struct MBCalendar: Hashable, Sendable {
    let title: String
    let id: String
    let source: String
    let email: String?
    let color: NSColor
    /// The EventKit account (`EKSource`) the calendar belongs to.
    let sourceID: String?

    init(
        title: String,
        id: String,
        source: String?,
        email: String?,
        color: NSColor,
        sourceID: String? = nil
    ) {
        self.title = title
        self.id = id
        self.source = source ?? "unknown"
        self.email = email
        self.color = color
        self.sourceID = sourceID
    }
}

//
//  EventResponseCard.swift
//  MeetingBar
//

import SwiftUI

/// An answer being chosen in the details panel. The popover controller keeps
/// it, so the panel can be refitted around the card as it opens and changes.
struct EventResponseDraft: Equatable {
    let eventID: String
    /// `nil` until an answer is picked, unless the event already has one.
    var response: MBEventResponse?
    var scope: MBEventResponseScope = .thisEvent
    var isChoosingScope = false
}

/// Opened from the status chip. A repeating event asks a second question,
/// which of its events the answer covers, before anything is sent.
struct EventResponseCard: View {
    let event: TimelineEventPresentation
    let draft: EventResponseDraft
    let onChange: @MainActor (EventResponseDraft?) -> Void
    let onSend: @MainActor (MBEventResponse, MBEventResponseScope) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if draft.isChoosingScope, let response {
                scopeStep(response)
            } else {
                answerStep
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .buttonStyle(TimelineButtonStyle())
    }

    private var response: MBEventResponse? {
        draft.response ?? MBEventResponse.allCases.first { $0.attendeeStatus == event.event.participationStatus }
    }

    private var answerStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            header("status_bar_details_rsvp_question".loco())
            Picker("", selection: responseBinding) {
                ForEach(MBEventResponse.allCases, id: \.self) { response in
                    Text(Self.answerTitle(response)).tag(Optional(response))
                }
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            footer {
                if event.canRespondToSeries {
                    primaryButton("status_bar_details_rsvp_next".loco()) { response in
                        onChange(EventResponseDraft(eventID: draft.eventID, response: response, scope: draft.scope, isChoosingScope: true))
                    }
                } else {
                    primaryButton("status_bar_details_rsvp_send".loco()) { onSend($0, .thisEvent) }
                }
            }
        }
    }

    private func scopeStep(_ response: MBEventResponse) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            header("status_bar_details_rsvp_scope_title".loco(Self.answerTitle(response))) {
                Button {
                    var draft = draft
                    draft.isChoosingScope = false
                    onChange(draft)
                } label: {
                    Label("status_bar_details_rsvp_back".loco(), systemImage: "chevron.left")
                        .labelStyle(.iconOnly)
                }
                .buttonStyle(TimelineButtonStyle(isIconOnly: true))
                .help("status_bar_details_rsvp_back".loco())
            }
            Picker("", selection: scopeBinding) {
                Text("status_bar_details_rsvp_scope_this".loco()).tag(MBEventResponseScope.thisEvent)
                Text("status_bar_details_rsvp_scope_all".loco()).tag(MBEventResponseScope.allEvents)
            }
            .pickerStyle(.radioGroup)
            .labelsHidden()
            footer {
                primaryButton("status_bar_details_rsvp_send".loco()) { onSend($0, draft.scope) }
            }
        }
    }

    private func header(_ title: String, @ViewBuilder leading: () -> some View = { EmptyView() }) -> some View {
        HStack(spacing: 6) {
            leading()
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
            Spacer(minLength: 0)
            Button {
                onChange(nil)
            } label: {
                Label("general_cancel".loco(), systemImage: "xmark")
                    .labelStyle(.iconOnly)
            }
            .buttonStyle(TimelineButtonStyle(isIconOnly: true))
            .help("general_cancel".loco())
        }
    }

    private func footer(@ViewBuilder _ content: () -> some View) -> some View {
        HStack {
            Spacer(minLength: 0)
            content()
        }
    }

    private func primaryButton(_ title: String, action: @escaping @MainActor (MBEventResponse) -> Void) -> some View {
        Button(title) {
            if let response { action(response) }
        }
        .buttonStyle(TimelineButtonStyle(tint: .accentColor))
        .disabled(response == nil)
    }

    private var responseBinding: Binding<MBEventResponse?> {
        Binding(
            get: { response },
            set: { response in
                var draft = draft
                draft.response = response
                onChange(draft)
            }
        )
    }

    private var scopeBinding: Binding<MBEventResponseScope> {
        Binding(
            get: { draft.scope },
            set: { scope in
                var draft = draft
                draft.scope = scope
                onChange(draft)
            }
        )
    }

    /// Google Calendar's own words for the answers.
    static func answerTitle(_ response: MBEventResponse) -> String {
        switch response {
        case .accepted: return "status_bar_details_rsvp_yes".loco()
        case .declined: return "status_bar_details_rsvp_no".loco()
        case .tentative: return "status_bar_details_rsvp_maybe".loco()
        }
    }
}

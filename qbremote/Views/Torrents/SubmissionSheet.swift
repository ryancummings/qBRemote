import SwiftUI

/// The frame for a sheet that sends one change to the server: the title, the Cancel and
/// confirm buttons, and the result. After a success it closes itself.
struct SubmissionSheet<Content: View>: View {
    let title: String
    var confirmTitle = "Apply"
    var confirmIdentifier = "apply_button"
    let successMessage: String
    let state: SubmissionState
    var canSubmit = true
    let submit: () async -> Void
    /// Closes the screens behind this sheet. It does not run if the user closed the sheet before
    /// the server answered, because another sheet can be open by then.
    let onSuccess: () -> Void
    @ViewBuilder let content: Content

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                content

                switch state {
                case .success:
                    Section {
                        Label(successMessage, systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    }
                case .failure(let message):
                    Section {
                        Label(message, systemImage: "xmark.circle.fill")
                            .foregroundStyle(.red)
                    }
                case .idle, .submitting:
                    EmptyView()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if state == .submitting {
                        ProgressView()
                    } else {
                        Button(confirmTitle) { Task { await submit() } }
                            .accessibilityIdentifier(confirmIdentifier)
                            .disabled(!canSubmit)
                    }
                }
            }
        }
        .task(id: state) {
            guard state == .success else { return }
            onSuccess()
            try? await Task.sleep(for: .seconds(0.6))
            dismiss()
        }
        .presentationSizing(.form)
    }
}

/// Tappable values that fill in a text field.
struct SuggestionRows: View {
    let suggestions: [String]
    var icon = "arrow.up.left"
    let onPick: (String) -> Void

    var body: some View {
        ForEach(suggestions, id: \.self) { suggestion in
            Button {
                onPick(suggestion)
            } label: {
                HStack {
                    Text(suggestion)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundColor(.primary)
                    Spacer()
                    Image(systemName: icon)
                        .foregroundColor(.secondary)
                        .imageScale(.small)
                }
            }
        }
    }
}

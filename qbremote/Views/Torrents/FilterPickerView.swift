import SwiftUI

struct FilterPickerView: View {
    @Binding var activeFilter: TorrentFilter
    let connectionStateID: String

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // Lead-in spacer for consistent padding when resetting scroll
                    Color.clear
                        .frame(width: 8) // 8 (frame) + 8 (HStack spacing) = 16px padding
                        .id("FILTER_START")
                    
                    ForEach(TorrentFilter.allCases, id: \.self) { filter in
                        FilterChip(
                            title: filter.rawValue,
                            icon: filter.icon,
                            isSelected: activeFilter == filter
                        ) {
                            activeFilter = filter
                        }
                        .id(filter)
                    }
                    
                    Color.clear
                        .frame(width: 16)
                }
            }
            .frame(height: 52)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .scrollBounceBehavior(.basedOnSize, axes: .vertical)
            .contentShape(Rectangle())
            .background {
                GeometryReader { geo in
                    Color.clear
                        .onChange(of: geo.size.width) { _, _ in
                            // Smoothly scroll back to start instead of recreating view with .id()
                            withAnimation(.spring(duration: 0.3)) {
                                proxy.scrollTo("FILTER_START", anchor: .leading)
                            }
                        }
                }
            }
            .onChange(of: connectionStateID) { _, _ in
                // Also reset on server switch
                withAnimation(.spring(duration: 0.3)) {
                    proxy.scrollTo("FILTER_START", anchor: .leading)
                }
            }
        }
    }
}

// MARK: - Filter Chip

private struct FilterChip: View {
    let title: String
    let icon: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline)
                .fontWeight(isSelected ? .semibold : .regular)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color.primary.opacity(0.1))
                .foregroundStyle(isSelected ? .white : .primary)
                .clipShape(Capsule())
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.15), value: isSelected)
    }
}

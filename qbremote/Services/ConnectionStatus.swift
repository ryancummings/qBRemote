import SwiftUI

// MARK: - Connection Status

enum ConnectionStatus: Equatable {
    case connecting
    case connected
    case error(String)

    var color: Color {
        switch self {
        case .connecting: return .orange
        case .connected:  return .green
        case .error:      return .red
        }
    }

    var label: String {
        switch self {
        case .connecting:     return "Connecting…"
        case .connected:      return "Connected"
        case .error(let msg): return msg
        }
    }

    var systemImage: String {
        switch self {
        case .connecting: return "arrow.triangle.2.circlepath"
        case .connected:  return "checkmark.circle.fill"
        case .error:      return "xmark.circle.fill"
        }
    }
}

import SwiftUI
import UIKit

/// Design tokens. Views use these instead of literal colours, sizes or fonts.
enum Theme {
    enum Palette {
        /// Behind the video and in the stage area.
        static let stage = Color(red: 0.020, green: 0.020, blue: 0.024)
        /// App chrome: bars, panels, sidebar.
        static let chrome = Color(red: 0.043, green: 0.043, blue: 0.047)
        /// Raised controls on the chrome (segmented groups, inputs).
        static let control = Color(red: 0.098, green: 0.098, blue: 0.106)
        static let controlPressed = Color(red: 0.149, green: 0.149, blue: 0.161)
        static let separator = Color.white.opacity(0.08)

        static let textPrimary = Color.white.opacity(0.94)
        static let textSecondary = Color.white.opacity(0.62)
        static let textTertiary = Color.white.opacity(0.40)

        /// The single accent: active state and the primary action.
        static let accent = Color(red: 0.831, green: 1.0, blue: 0.227)
        /// Text and icons placed on the accent.
        static let onAccent = Color.black
        /// Warnings that need attention (heat, storage, failed upload).
        static let warning = Color(red: 1.0, green: 0.78, blue: 0.16)
        /// Reserved for recording and the live mode. Nothing else is red.
        static let recording = Color(red: 1.0, green: 0.231, blue: 0.188)
    }

    enum Space {
        static let xxs: CGFloat = 2
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    enum Size {
        /// Minimum touch target.
        static let touch: CGFloat = 44
        /// Primary actions used in a hurry on the bench (clip, markers).
        static let benchTouch: CGFloat = 60
        static let barHeight: CGFloat = 52
        static let timelineHeight: CGFloat = 36
        static let scrubberHeight: CGFloat = 40
    }

    enum Radius {
        static let control: CGFloat = 8
        static let panel: CGFloat = 10
    }

    enum Font {
        static let title = SwiftUI.Font.system(size: 20, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 15, weight: .regular)
        static let label = SwiftUI.Font.system(size: 13, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 12, weight: .regular)
        /// Timecode and durations: fixed-width digits so they do not jitter.
        static let timecode = SwiftUI.Font.system(size: 15, weight: .medium).monospacedDigit()
        static let timecodeSmall = SwiftUI.Font.system(size: 12, weight: .regular).monospacedDigit()
    }
}

extension UIColor {
    static let coachframeAccent = UIColor(Theme.Palette.accent)
    static let coachframeRecording = UIColor(Theme.Palette.recording)
}

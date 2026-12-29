import SwiftUI
import WidgetKit

@main struct CanParkWidgets: WidgetBundle {
    var body: some Widget {
        ParkedWidget()
        ParkedCountdown()
        if #available(iOS 18, *) { ParkHereControl() }
    }
}

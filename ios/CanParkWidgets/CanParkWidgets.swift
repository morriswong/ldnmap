import SwiftUI
import WidgetKit

@main struct CanParkWidgets: WidgetBundle {
    var body: some Widget {
        ParkedWidget()
        FindParkingWidget()
        ParkedCountdown()
        if #available(iOS 18, *) { ParkHereControl(); FindParkingControl() }
    }
}

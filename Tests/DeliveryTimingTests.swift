import Foundation

@main
struct DeliveryTimingTests {
    static func main() {
        precondition(DeliveryTiming.remainingSettle(after: 0.24, clicked: false) == 0)
        precondition(DeliveryTiming.remainingSettle(after: 0.24, clicked: true) == 0)
        precondition(abs(DeliveryTiming.remainingSettle(after: 0.1, clicked: true) - 0.12) < 0.0001)
        precondition(DeliveryTiming.remainingSettle(after: 0, clicked: false) == 0.02)
        precondition(RemoteScreen.isRemote("com.apple.ScreenSharing"))
        precondition(!RemoteScreen.isRemote("com.apple.TextEdit"))
        precondition(!RemoteScreen.isRemote(nil))
        precondition(RemoteScreen.pasteDelay(remote: true) > RemoteScreen.pasteDelay(remote: false))
        print("Delivery timing tests passed: normal transcription avoids the old 160ms wait; quick clicks retain focus settling")
    }
}

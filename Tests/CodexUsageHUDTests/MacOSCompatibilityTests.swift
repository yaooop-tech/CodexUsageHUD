import AppKit
import Testing
@testable import CodexUsageHUD

struct MacOSCompatibilityTests {
    @Test @MainActor func hudContentClippingIsExplicit() {
        let contentView = NSView()
        HUDContentClipping.apply(to: contentView)

        #expect(contentView.clipsToBounds)
        #expect(contentView.layer?.masksToBounds == true)

        let ringHost = ActivityRingHost()
        #expect(ringHost.clipsToBounds)
        #expect(ringHost.layer?.masksToBounds == true)
    }
}

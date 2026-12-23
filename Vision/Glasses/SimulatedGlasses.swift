#if DEBUG
import Foundation
import MWDATMockDevice

/// Meta's own simulated glasses playing a sample video, for building and testing without a real
/// pair. The rest of the app cannot tell the difference.
enum SimulatedGlasses {
    static func putAway() {
        if MockDeviceKit.shared.isEnabled { MockDeviceKit.shared.disable() }
    }

    static func wear() throws {
        let kit = MockDeviceKit.shared
        if !kit.isEnabled { kit.enable() }
        kit.pairedDevices.forEach(kit.unpairDevice)

        guard let video = Bundle.main.url(forResource: "SampleFeed", withExtension: "mp4") else {
            throw ConnectionProblem("SampleFeed.mp4 is missing from the app.")
        }
        let glasses = try kit.pairGlasses(model: .rayBanMeta)
        glasses.services.camera.setCameraFeed(fileURL: video)
        glasses.powerOn()
        glasses.unfold()
        glasses.don()
    }
}
#endif

import FlutterMacOS
import AppKit

public class SwiftNitroMediaPickerPlugin: NSObject, FlutterPlugin, NitroMediaPickerImplementationProvider {
    public static func register(with registrar: FlutterPluginRegistrar) {
        registerNitroMediaPickerImplementation()
    }

    /// Also how the generated registry finds the implementation in a host
    /// that never calls register(with:) (DartNative).
    public static func registerNitroMediaPickerImplementation() {
        NitroMediaPickerRegistry.register(NitroMediaPickerImpl())
    }
}

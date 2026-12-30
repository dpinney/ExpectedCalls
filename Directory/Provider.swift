import CallKit

final class Provider: CXCallDirectoryProvider {
    override func beginRequest(with context: CXCallDirectoryExtensionContext) {
        do {
            let entries = try Store.read()
            if context.isIncremental { context.removeAllIdentificationEntries() }
            for entry in entries {
                context.addIdentificationEntry(withNextSequentialPhoneNumber: entry.number,
                                               label: entry.label)
            }
            context.completeRequest()
        } catch {
            context.cancelRequest(withError: error)
        }
    }
}

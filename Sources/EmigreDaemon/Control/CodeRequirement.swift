// Role: Builds the code signing requirement an XPC client must satisfy.

import Foundation
import Security

/// A requirement that matches only the code signed at this path right now. The
/// hash is read on every connection, because each rebuild changes it.
/// - Parameters:
///   - path: The installed app or extension bundle to pin.
///   - identifier: The signing identifier the client must have.
/// - Returns: A code requirement string, or `nil` if the signature is unreadable.
func pinnedRequirement(path: String, identifier: String) -> String? {
	var code: SecStaticCode?
	let url = URL(fileURLWithPath: path) as CFURL
	guard SecStaticCodeCreateWithPath(url, [], &code) == errSecSuccess, let staticCode = code else { return nil }
	var information: CFDictionary?
	guard SecCodeCopySigningInformation(staticCode, [], &information) == errSecSuccess,
		let dictionary = information as? [String: Any],
		let hash = dictionary[kSecCodeInfoUnique as String] as? Data else { return nil }
	let hex = hash.map { String(format: "%02x", $0) }.joined()
	return "identifier \"\(identifier)\" and cdhash H\"\(hex)\""
}

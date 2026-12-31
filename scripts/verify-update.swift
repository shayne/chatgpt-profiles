import CryptoKit
import Foundation

let arguments = CommandLine.arguments
guard arguments.count == 5 else {
    fatalError("Expected appcast, archive, Info.plist and download prefix")
}
let feed = try XMLDocument(contentsOf: URL(fileURLWithPath: arguments[1]))
let archive = try Data(contentsOf: URL(fileURLWithPath: arguments[2]))
let plist = try Data(contentsOf: URL(fileURLWithPath: arguments[3]))
guard let info = try PropertyListSerialization.propertyList(from: plist, format: nil) as? [String: Any],
      let key = info["SUPublicEDKey"] as? String, let keyBytes = Data(base64Encoded: key),
      let item = try feed.nodes(forXPath: "/rss/channel/item").first as? XMLElement,
      let enclosure = item.elements(forName: "enclosure").first,
      let signatureText = enclosure.attribute(forName: "sparkle:edSignature")?.stringValue,
      let signature = Data(base64Encoded: signatureText),
      enclosure.attribute(forName: "url")?.stringValue == arguments[4] + "ChatGPTProfiles.zip",
      enclosure.attribute(forName: "length")?.stringValue == String(archive.count),
      item.elements(forName: "sparkle:version").first?.stringValue == info["CFBundleVersion"] as? String,
      item.elements(forName: "sparkle:shortVersionString").first?.stringValue == info["CFBundleShortVersionString"] as? String
else {
    fatalError("The update feed does not match the packaged app")
}
let publicKey = try Curve25519.Signing.PublicKey(rawRepresentation: keyBytes)
guard publicKey.isValidSignature(signature, for: archive) else {
    fatalError("The archive failed Sparkle signature verification")
}
print("Verified update version, download URL, length and Sparkle signature")

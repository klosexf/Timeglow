// Validate the signed GitHub assets with the public key embedded in the app.
// Usage: xcrun swift scripts/verify-update.swift UpdateInfo.plist path/to/appcast.xml path/to/Timeglow-X.Y.dmg
import CryptoKit
import Foundation

func require(_ test: Bool, _ reason: String) {
    if !test { FileHandle.standardError.write(Data((reason + "\n").utf8)); exit(1) }
}
require(CommandLine.arguments.count == 4, "Expected plist, signed XML and DMG.")
let urls = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: urls[0]), format: nil) as? [String:Any]
let key = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: plist?["SUPublicEDKey"] as? String ?? "") ?? Data())
let feed = try Data(contentsOf: urls[1])
let marker = Data("<!-- sparkle-signatures:".utf8)
guard let range = feed.range(of: marker, options: .backwards) else { print("Missing appcast signature."); exit(1) }
let xml = feed.prefix(range.lowerBound)
let trailer = String(decoding: feed[range.upperBound...], as: UTF8.self).split(whereSeparator: \.isWhitespace)
require(trailer.count == 5 && trailer[0] == "edSignature:" && trailer[2] == "length:" && trailer[4] == "-->", "Unexpected signature trailer.")
require(Int(trailer[3]) == xml.count, "Incorrect feed length.")
require(key.isValidSignature(Data(base64Encoded: String(trailer[1])) ?? Data(), for: xml), "Invalid feed signature.")
let doc = try XMLDocument(data: Data(xml), options: [.nodeLoadExternalEntitiesNever])
let enclosures = try doc.nodes(forXPath: "/rss/channel/item/enclosure")
guard enclosures.count == 1, let file = enclosures.first as? XMLElement,
      let signature = file.attribute(forName: "sparkle:edSignature")?.stringValue,
      let archive = file.attribute(forName: "url")?.stringValue,
      let version = file.parent?.children?.first(where: { $0.localName == "shortVersionString" })?.stringValue
else { print("Expected a single signed update."); exit(1) }
let dmg = try Data(contentsOf: urls[2], options: .mappedIfSafe)
require(archive == "https://github.com/klosexf/Timeglow/releases/download/v\(version)/Timeglow-\(version).dmg", "Unexpected download URL.")
require(file.attribute(forName: "length")?.stringValue == String(dmg.count), "Incorrect DMG length.")
require(key.isValidSignature(Data(base64Encoded: signature) ?? Data(), for: dmg), "Invalid DMG signature.")
print("Timeglow \(version) feed and DMG signatures verified.")

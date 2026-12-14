import CloudKit
import Foundation

/// How a synced value sits in a CloudKit record. The value travels as one JSON payload in an
/// encrypted field, so history and tabs are end-to-end encrypted and the schema never grows
/// with the model: four record types, three fields each.
public enum CloudKitRecordCoding {
    public static let zoneName = "Spine"
    public static let payloadKey = "payload"
    public static let modifiedAtKey = "modifiedAt"
    public static let versionKey = "version"
    /// Bumped when a payload changes shape in a way older builds can't read.
    public static let version: Int64 = 1

    public static var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: zoneName) }

    public static func recordID(for id: SyncID, zoneID: CKRecordZone.ID = zoneID) -> CKRecord.ID {
        CKRecord.ID(recordName: id.recordName, zoneID: zoneID)
    }

    /// A record ready to save: the server's last copy when there is one, so the save isn't a conflict.
    public static func record(for remote: RemoteRecord, zoneID: CKRecordZone.ID = zoneID) throws -> CKRecord {
        let id = remote.value.id
        let record = remote.systemFields.flatMap(decodeSystemFields)
            ?? CKRecord(recordType: id.kind.rawValue, recordID: recordID(for: id, zoneID: zoneID))
        record.encryptedValues[payloadKey] = try remote.value.payload()
        record[modifiedAtKey] = remote.modifiedAt as NSDate
        record[versionKey] = version as NSNumber
        return record
    }

    /// The value a fetched record holds. Nil for a record this build can't read.
    public static func remote(from record: CKRecord) -> RemoteRecord? {
        guard let kind = SyncKind(rawValue: record.recordType),
              SyncID(recordName: record.recordID.recordName)?.kind == kind,
              let payload = record.encryptedValues[payloadKey] as? Data,
              let value = try? SyncValue(kind: kind, payload: payload),
              value.id.recordName == record.recordID.recordName else { return nil }
        let modifiedAt = record[modifiedAtKey] as? Date ?? record.modificationDate ?? .distantPast
        return RemoteRecord(value: value, modifiedAt: modifiedAt, systemFields: encodeSystemFields(of: record))
    }

    public static func encodeSystemFields(of record: CKRecord) -> Data {
        let archiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: archiver)
        archiver.finishEncoding()
        return archiver.encodedData
    }

    public static func decodeSystemFields(_ data: Data) -> CKRecord? {
        guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { return nil }
        unarchiver.requiresSecureCoding = true
        defer { unarchiver.finishDecoding() }
        return CKRecord(coder: unarchiver)
    }
}

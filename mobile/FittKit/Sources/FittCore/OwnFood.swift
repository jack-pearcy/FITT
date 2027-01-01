import Foundation

/// The body of `POST /my-foods` and `PUT /my-foods/{id}`: a food typed in as it
/// stands on the label, with the numbers of one serving. The server works out the
/// rest. The client id is made once, when the form opens, and every retry sends
/// the same one.
public struct NewOwnFood: Codable, Equatable, Sendable {
    public let clientId: String
    public let name: String
    public let brand: String?
    /// 8 to 14 digits. For a UPC-E only the number the barcode route gave back.
    public let gtin: String?
    /// Such as "2 slices".
    public let servingLabel: String?
    /// What one serving weighs, in `servingUnit`. Both or neither.
    public let servingAmount: Decimal?
    /// `g` or `ml` only.
    public let servingUnit: FoodUnit?
    public let nutrients: Nutrients

    public init(
        name: String, brand: String? = nil, gtin: String? = nil, servingLabel: String? = nil,
        servingAmount: Decimal? = nil, servingUnit: FoodUnit? = nil, nutrients: Nutrients, clientId: UUID = UUID()
    ) {
        self.clientId = ClientId.text(clientId)
        self.name = name
        self.brand = brand
        self.gtin = gtin
        self.servingLabel = servingLabel
        self.servingAmount = servingAmount
        self.servingUnit = servingUnit
        self.nutrients = nutrients
    }
}

/// One of the user's own foods, with the values as they were typed.
public struct OwnFood: Decodable, Equatable, Identifiable, Sendable {
    public let id: Int64
    /// Names it in the diary and in a search, like any other food.
    public let ref: String
    public let name: String
    public let brand: String?
    public let gtin: String?
    public let servingLabel: String?
    public let servingAmount: Decimal?
    public let servingUnit: FoodUnit?
    public let nutrients: Nutrients
}

/// The barcodes on food packages. Eight digits can be an EAN-8 or a UPC-E, which
/// are different numbers, so the server is told which one the scanner read.
public enum BarcodeType: String, Codable, Sendable {
    case ean13 = "EAN13"
    case ean8 = "EAN8"
    case upcA = "UPCA"
    case upcE = "UPCE"
    case itf14 = "ITF14"
}

public enum BarcodeAnswer: Equatable, Sendable {
    case found(Food)
    /// Nobody knows it. `gtin` goes into the food the user then types in.
    case unknown(gtin: String?)

    /// The server's code for this answer, which tells it from any other 404.
    public static let unknownCode = "BARCODE_UNKNOWN"
}

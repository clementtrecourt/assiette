import XCTest
@testable import Assiette

/// Names that no rule or dataset icon covers (scanned products, quick adds, custom foods):
/// the database search must still find an icon for nearly all of them.
final class FoodAutoIconTests: XCTestCase {
    private static let names = [
        "Morceaux de Thon",
        "Amora Croq'Vert Cornichons Extra-Fins aux Épices & Aromate 210g",
        "Sauce condimentaire.",
        "Petit pain au chocolat (pâte à tartiner)",
        "Cacao 100%",
        "3 biscuits au chocolat noir",
        "Assortiment de 3 biscuits chocolatés",
        "Barre chocolat noir fourrée",
        "Salade de mâche et tomates",
        "Morceau de baguette",
        "Poulet à la crème et frites maison",
        "Tarte sablée aux fraises",
        "Croûtons l'Original - saveur ail",
        "Galettes de Maïs",
        "Purée de Tomates",
        "Panzani coquillettes 3 minutes 500g",
        "Schoko-Bons",
        "Pommes rissolées",
        "Thon entier au naturel",
        "Crème légère semi-épaisse",
        "Kinder Bueno (2 barres)",
        "Légumes au Four Mélange Provençal",
        "Jambon de Paris sans couenne 10 tranches cuit à l\\'etouffée",
        "Poulet cuit",
        "Saumon Fumé",
        "Chipolatas Label Rouge",
        "Mozzarella râpée",
        "Viande haché 5%",
        "Galettes de riz complet",
        "Kinder bueno",
        "Creme légère liquide 12%",
        "protein clear drink",
        "4 burgers géants",
        "Dessert noir",
        "Le supérieur à l'étouffée -25 % de sel",
        "Barre protéinée saveur caramel",
        "Sauce façon chinoise",
        "Egg wafers",
        "Maizena Fleur de Maïs Sans gluten 700g Format Familial",
        "Tiramisu en pot",
        "Tiramisu au Speculoos",
        "2 Kinder Schoko-Bons",
        "Gâteau enrobé de chocolat noir",
        "Double burger sauce poivre et frites",
        "Spaghettis bolognaise",
        "Croissant aux amandes et chocolat",
        "Crêpe chocolat",
        "Pommes frites allumettes",
        "POM'POTES Compotes Gourdes Pomme Nature 4x90g",
        "Caramel Cookie Flavor Pocket Protein",
    ]

    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(FoodDatabase.shared.isAvailable, "foods.sqlite unavailable")
    }

    func testScannedAndQuickAddNamesGetASpecificIcon() async {
        var found = 0
        for name in Self.names {
            let choice = await FoodAutoIcon(defaults: UserDefaults(suiteName: "FoodAutoIconTests")!).icon(for: name)
            if choice != nil { found += 1 }
            print("AUTOICON|\(name)|\(choice.map { "\($0)" } ?? "generic")")
        }
        print("AUTOICON-TOTAL|\(found)/\(Self.names.count)")
        XCTAssertGreaterThanOrEqual(Double(found) / Double(Self.names.count), 0.8)
    }

    func testGenericFallbackIsBundled() {
        XCTAssertTrue(FoodEmojiMatcher.hasAsset(FoodAutoIcon.generic))
    }

    func testAnswersAreRememberedPerName() async {
        let defaults = UserDefaults(suiteName: "FoodAutoIconMemory")!
        defaults.removePersistentDomain(forName: "FoodAutoIconMemory")
        let first = await FoodAutoIcon(defaults: defaults).icon(for: "Morceaux de Thon")
        XCTAssertNotNil(defaults.dictionary(forKey: "food.autoIcons")?["morceaux de thon"])
        let again = await FoodAutoIcon(defaults: defaults).icon(for: "  morceaux de thon ")
        XCTAssertEqual(first, again)
    }
}

import XCTest

/// Uses the app as its owner does: taps, types, checks what the screens then say.
/// Each test starts from the same demo journal, in memory (`-throwaway`).
class RobotCase: XCTestCase {
    let app = XCUIApplication()

    override func setUp() {
        continueAfterFailure = false
        launch()
    }

    func launch(_ extra: [String] = []) {
        app.launchArguments = ["-demo", "-throwaway", "-AppleLanguages", "(fr)", "-AppleLocale", "fr_FR"] + extra
        app.launch()
        XCTAssertTrue(app.tabBars.buttons["Accueil"].waitForExistence(timeout: 60), "the app does not start")
        XCTAssertTrue(element(startingWith: "Vos habitudes").waitForExistence(timeout: 60), "no demo data")
    }

    override func tearDown() {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = name
        picture.lifetime = .deleteOnSuccess
        add(picture)
    }

    // MARK: Finding

    func element(_ label: String) -> XCUIElement { all("label == %@", label).firstMatch }
    func element(startingWith label: String) -> XCUIElement { all("label BEGINSWITH %@", label).firstMatch }
    func element(containing label: String) -> XCUIElement { all("label CONTAINS %@", label).firstMatch }
    func all(_ format: String, _ value: String) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: format, value))
    }

    // MARK: Acting

    func tap(_ target: XCUIElement, _ what: String = "", file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(target.waitForExistence(timeout: 12), "missing: \(what.isEmpty ? target.description : what)", file: file, line: line)
        // The page may still be sliding in.
        for _ in 0..<20 where !target.isHittable { usleep(150_000) }
        if target.isHittable { target.tap() } else { target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
    }

    func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons.matching(NSPredicate(format: "label == %@", label))
        let shown = button.firstMatch.waitForExistence(timeout: 12) ? button.allElementsBoundByIndex.first(where: \.isHittable) ?? button.firstMatch : element(label)
        tap(shown, label, file: file, line: line)
    }

    func tab(_ name: String, file: StaticString = #filePath, line: UInt = #line) { tap(app.tabBars.buttons[name], name, file: file, line: line) }

    /// Digits of the app's own keypads.
    func key(_ digits: String) { for digit in digits { tap(digit == "," ? "Virgule" : String(digit)) } }

    func see(_ target: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(target.waitForExistence(timeout: 12), "not shown: \(what)", file: file, line: line)
    }

    func gone(_ target: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<40 where target.exists { usleep(200_000) }
        XCTAssertFalse(target.exists, "still shown: \(what)", file: file, line: line)
    }

    func scrollTo(_ target: XCUIElement, _ what: String, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<12 where !(target.exists && target.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(target.exists, "not found while scrolling: \(what)", file: file, line: line)
    }

    /// Down the journal until `target` is clear of its header: where the timeline starts depends on the
    /// time, and a food half hidden counts as reachable while the tap lands on the header.
    func bringBelowHeader(_ target: XCUIElement) {
        for _ in 0..<8 where !target.exists || target.frame.minY < 200 { app.swipeDown(velocity: .slow) }
    }

    func openSearch(_ text: String) {
        tap("Rechercher un aliment")
        let field = app.textFields["Rechercher un aliment"]
        XCTAssertTrue(field.waitForExistence(timeout: 12))
        for _ in 0..<20 where !app.keyboards.firstMatch.exists { usleep(200_000) }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the keyboard does not come up by itself")
        field.typeText(text)
    }
}

final class JournalRobot: RobotCase {
    func testSearchLogsInOneTapAndUndoTakesItBack() {
        openSearch("tofu")
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Noter '")).firstMatch
        see(add, "a result to log")
        let name = String(add.label.dropFirst("Noter ".count))
        tap(add)
        see(app.buttons["Retirer \(name)"], "the row ticked")
        tap("Annuler")
        see(app.buttons["Noter \(name)"].firstMatch, "the row free again, the search as it was")
        see(app.keyboards.firstMatch, "the keyboard with it")
        tap(app.buttons["Noter \(name)"].firstMatch)
        tap("Terminé")
        tab("Journal")
        scrollTo(element(startingWith: "\(name), "), name)
    }

    func testQuantityScreenKeepsTheSearchBehind() {
        openSearch("tofu")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'tofu' AND NOT label BEGINSWITH 'Noter '")).firstMatch
        tap(row, "first result")
        see(app.buttons["Ajouter et continuer"], "the quantity screen")
        gone(app.keyboards.firstMatch, "the system keyboard under the keypad")
        tap("Retour")
        XCTAssertEqual(app.textFields["Rechercher un aliment"].value as? String, "tofu")
        see(app.keyboards.firstMatch, "the keyboard back with the search")
        tap(row, "first result again")
        key("150")
        tap("Ajouter et continuer")
        let field = app.textFields["Rechercher un aliment"]
        see(field, "the search")
        XCTAssertNotEqual(field.value as? String, "tofu", "ready for the next food")
        see(app.keyboards.firstMatch, "the keyboard for the next food")
    }

    func testTheMealChosenAboveIsTheOneLogged() {
        openSearch("tofu")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'tofu' AND NOT label BEGINSWITH 'Noter '")).firstMatch, "first result")
        see(app.buttons["Ajouter et continuer"], "the quantity screen")
        let current = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Repas : '")).firstMatch
        let meal = current.label.hasSuffix("Dîner") ? "Déjeuner" : "Dîner"
        tap(current, "meal menu")
        tap(meal)
        see(app.buttons["Repas : \(meal)"], "the header with \(meal)")
        // Scrolls the part above the keypad.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)))
        see(app.staticTexts[meal], "\(meal) on the quantity screen")
    }

    func testAddingFromAccueilGoesToTodayWhateverTheJournalShows() {
        tab("Journal")
        tap("Jour précédent")
        see(element(startingWith: "Journal, Hier"), "yesterday's title")
        tap("Jour précédent")
        see(app.buttons["Aujourd'hui"], "the way back to today")
        tab("Accueil")
        openSearch("tofu")
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Noter '")).firstMatch
        see(add, "a result")
        let name = String(add.label.dropFirst("Noter ".count))
        tap(add)
        tap("Terminé")
        tab("Journal")
        XCTAssertFalse(element(startingWith: "\(name), ").exists, "logged on the day that was on screen in the journal")
        tap("Aujourd'hui")
        scrollTo(element(startingWith: "\(name), "), "\(name) today")
    }

    func testQuantityCorrectedInTheJournalThenDeletedAndBack() {
        tab("Journal")
        let banana = element(startingWith: "Changer la quantité de Banane")
        bringBelowHeader(banana)
        tap(banana, "banana's quantity")
        key("90")
        tap("OK")
        see(element("Changer la quantité de Banane, 90 grammes"), "90 g")
        tap(element(startingWith: "Banane, "), "banana")
        see(app.buttons["Enregistrer"], "the entry")
        tap("Supprimer")
        gone(element(startingWith: "Banane, "), "banana")
        tap("Annuler")
        see(element("Changer la quantité de Banane, 90 grammes"), "banana back with 90 g")
    }

    func testQuickAddGoesFromFieldToField() {
        tap("Rechercher un aliment")
        tap("Rapide")
        for _ in 0..<30 where !app.keyboards.firstMatch.exists { usleep(200_000) }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "no keyboard")
        app.typeText("50")
        tap("Champ suivant")
        app.typeText("20")
        tap("Champ suivant")
        app.typeText("10")
        see(element(containing: "370"), "50 × 4 + 20 × 4 + 10 × 9 = 370 kcal")
        tap("Ajouter au journal")
        see(app.tabBars.buttons["Accueil"], "back on Accueil")
        gone(app.keyboards.firstMatch, "keyboard")
    }

    func testAccueilTileLogsAndUndoes() {
        let tile = element(startingWith: "Banane, ")
        see(tile, "banana's tile")
        tap(tile)
        see(all("label BEGINSWITH 'Banane, ' AND label ENDSWITH %@", ", noté").firstMatch, "the tile marked as logged")
        tap("Annuler")
        gone(all("label BEGINSWITH 'Banane, ' AND label ENDSWITH %@", ", noté").firstMatch, "the mark")
    }

    /// After a chart, which hides the bottom bar: the keypad takes the place of that bar.
    func testQuantityTypedOnAnAccueilTileAfterAChart() {
        let card = element(startingWith: "Dépense, 7 derniers jours")
        scrollTo(card, "the expenditure card")
        tap(card)
        see(app.buttons["Comprendre cet écran"], "the chart")
        app.navigationBars.buttons.firstMatch.tap()
        see(element("Rechercher un aliment"), "the search bar back")
        let tile = element(startingWith: "Banane, ")
        for _ in 0..<8 where !(tile.exists && tile.isHittable) { app.swipeDown(velocity: .slow) }
        tile.press(forDuration: 1.2)
        see(app.buttons["OK"], "the keypad")
        key("150")
        tap("OK")
        see(element("Banane, 150 g, noté"), "150 g on the tile")
        see(element("Rechercher un aliment"), "the search bar back again")
    }

    /// The page takes a moment to leave: the second tap must not log a second time.
    func testDoubleTapLogsOnce() {
        openSearch("tofu")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'tofu' AND NOT label BEGINSWITH 'Noter '")).firstMatch, "first result")
        let add = app.buttons["Ajouter"]
        see(add, "Ajouter")
        add.doubleTap()
        tab("Journal")
        let logged = app.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Changer la quantité de' AND label CONTAINS[c] 'tofu'"))
        scrollTo(logged.firstMatch, "the food")
        XCTAssertEqual(logged.count, 1)
    }

    func testQuantityChangedInTheJournalCanBeTakenBack() {
        tab("Journal")
        let banana = element(startingWith: "Changer la quantité de Banane")
        bringBelowHeader(banana)
        let before = banana.label
        tap(banana, "banana's quantity")
        key("90")
        tap("OK")
        tap("Annuler")
        see(element(before), "the first quantity")
    }

    func testWaterCanBeTakenBack() {
        app.tabBars.buttons.element(boundBy: 2).press(forDuration: 0.8)
        let row = element(startingWith: "Eau")
        tap(row, "Eau")
        tap(element(startingWith: "+500"), "+500 ml")
        see(element("Eau : +500 ml"), "the notice")
        tap("Annuler")
        gone(element("Eau : +500 ml"), "the notice")
    }

    func testSpecialDayAndBack() {
        tab("Journal")
        tap("Options du jour")
        tap(element(startingWith: "Journée spéciale, je ne compte pas"), "special day")
        see(element(startingWith: "Correction"), "the correction")
        tap("Options du jour")
        tap("Compter à nouveau ce jour")
        gone(element(startingWith: "Correction"), "the correction")
    }
}

final class LibraryRobot: RobotCase {
    private func openFoods() {
        tab("Profil")
        scrollTo(element("Aliments et recettes"), "Aliments et recettes")
        tap("Aliments et recettes")
    }

    func testFoodCreatedWithACommaThenCorrectedIsLoggedRight() {
        openFoods()
        tap("Ajouter")
        tap("Nouvel aliment")
        for _ in 0..<30 where !app.keyboards.firstMatch.exists { usleep(200_000) }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the name is not ready to type")
        app.typeText("Robot")
        // Name, brand, barcode, then the calories, without looking for the field behind the keyboard.
        for _ in 0..<3 { tap("Suivant") }
        app.typeText("250,5")
        tap("Suivant")
        app.typeText("30")
        tap("Enregistrer")
        see(element(startingWith: "Robot"), "the food in the list")
        tap(element(startingWith: "Robot"), "Robot")
        let kcal = app.textFields["Calories"]
        see(kcal, "Calories")
        XCTAssertEqual(kcal.value as? String, "250,5")
        tap("Annuler")
        // Logged once, corrected, logged again from "Derniers".
        tab("Accueil")
        openSearch("Robot")
        tap("Noter Robot")
        tap("Terminé")
        openFoods()
        tap(element(startingWith: "Robot"), "Robot")
        let field = app.textFields["Calories"]
        tap(field, "Calories")
        field.typeText("400")
        XCTAssertEqual(field.value as? String, "400", "typing replaces the number already there")
        tap("Enregistrer")
        tab("Accueil")
        tap("Rechercher un aliment")
        scrollTo(element(startingWith: "Robot"), "Robot among the recent foods")
        XCTAssertTrue(element(startingWith: "Robot").label.contains("400"), "recent foods still show the old calories: \(element(startingWith: "Robot").label)")
    }

    func testRecipeWithAnIngredientThenDeletedAndBack() {
        openFoods()
        tap("Ajouter")
        tap("Nouvelle recette")
        for _ in 0..<30 where !app.keyboards.firstMatch.exists { usleep(200_000) }
        app.typeText("Recette robot")
        tap("Ajouter un ingrédient")
        for _ in 0..<30 where !app.keyboards.firstMatch.exists { usleep(200_000) }
        XCTAssertTrue(app.keyboards.firstMatch.exists, "the ingredient search is not ready to type")
        app.typeText("tofu")
        tap(app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'tofu'")).firstMatch, "an ingredient")
        let grams = app.textFields["Quantité"]
        see(grams, "the quantity")
        tap("Ajouter")
        see(element("Touchez un ingrédient pour modifier sa quantité, balayez pour le supprimer."), "the recipe with its ingredient")
        tap("Enregistrer")
        tap("Recettes")
        let recipe = element(startingWith: "Recette robot")
        see(recipe, "the recipe")
        recipe.swipeLeft(velocity: .slow)
        if app.buttons["Supprimer"].waitForExistence(timeout: 2) { tap("Supprimer") }
        gone(element(startingWith: "Recette robot"), "the recipe")
        tap("Annuler")
        see(element(startingWith: "Recette robot"), "the recipe back")
    }

    /// The keypad opens by itself in the morning: the weight must be readable without scrolling.
    func testMorningWeighInNeedsNoScroll() {
        launch(["-morning"])
        let weight = element("Poids à saisir")
        see(weight, "the weight to type")
        let firstKey = app.buttons["1"]
        see(firstKey, "the keypad")
        XCTAssertTrue(weight.frame.maxY <= firstKey.frame.minY && weight.frame.maxY > firstKey.frame.minY - 120,
                      "the weight is not right above the keys: \(weight.frame), keys \(firstKey.frame)")
        tap("Plus tard")
        gone(firstKey, "the keypad")
        let card = element(startingWith: "Votre poids ce matin")
        scrollTo(card, "the card")
        tap(card)
        see(weight, "the weight to type, again")
        key("850")
        see(element(containing: "Pesée enregistrée · 78,5"), "saved on its own")
        gone(card, "the card")
        tap("Annuler")
        see(card, "the card, once undone")
    }

    func testWeighInAddedDeletedAndBack() {
        app.tabBars.buttons.element(boundBy: 2).press(forDuration: 0.8)
        tap(element(startingWith: "Pesée"), "Pesée")
        let field = app.textFields["Poids"]
        see(field, "the weight")
        for _ in 0..<30 where !app.keyboards.firstMatch.exists { usleep(200_000) }
        app.typeText("77,75")
        XCTAssertEqual(field.value as? String, "77,75", "typing replaces the number already there")
        tap("Enregistrer")
        gone(field, "the sheet")
        let weights = element(startingWith: "Pesées, 7 dernières")
        scrollTo(weights, "the weigh-ins card")
        tap(weights)
        see(element(containing: "77,75"), "77,75 kg")
        element(containing: "77,75").swipeLeft(velocity: .slow)
        if app.buttons["Supprimer"].waitForExistence(timeout: 2) { tap("Supprimer") } else if app.buttons["Delete"].exists { tap("Delete") }
        gone(element(containing: "77,75"), "77,75 kg")
        tap("Annuler")
        see(element(containing: "77,75"), "77,75 kg back")
    }

    func testSettingsStayAsLeft() {
        tab("Profil")
        tap(app.buttons.matching(NSPredicate(format: "label == 'Journal'")).allElementsBoundByIndex.first { !app.tabBars.buttons["Journal"].frame.intersects($0.frame) } ?? element("Journal"), "journal settings")
        let toggle = app.switches["Masquer les heures vides"]
        see(toggle, "the switch")
        let before = toggle.value as? String
        toggle.switches.firstMatch.exists ? toggle.switches.firstMatch.tap() : toggle.tap()
        XCTAssertNotEqual(toggle.value as? String, before)
        app.navigationBars.buttons.firstMatch.tap()
        tap("Compte")
        see(app.textFields["Taille"], "Compte")
    }
}

final class ProgramRobot: RobotCase {
    /// Editing the goal used to reset the whole program to its defaults.
    func testGoalEditKeepsTheProgram() {
        tab("Programme")
        tap("Options du programme")
        tap("Modifier le programme")
        tap(element(startingWith: "Collaboratif"), "Collaboratif")
        for _ in 0..<8 where !app.buttons["Terminer"].exists { tap("Suivant") }
        tap("Terminer")
        see(element("Programme collaboratif"), "the collaborative program")
        tap(element(startingWith: "Objectif : "), "Objectif")
        tap("Suivant")
        tap("Terminer")
        see(element("Programme collaboratif"), "still collaborative after editing the goal")
    }

    func testWizardLeftHalfwayChangesNothing() {
        tab("Programme")
        tap("Options du programme")
        tap("Modifier le programme")
        tap(element(startingWith: "Manuel"), "Manuel")
        tap("Suivant")
        tap("Retour")
        tap("Retour")
        see(element("Programme coaché"), "the program as it was")
    }

    func testWeekdayTargetTypedOnTheWeek() {
        tab("Programme")
        let monday = element(startingWith: "lundi, ")
        scrollTo(monday, "monday")
        tap(monday)
        key("1800")
        tap("OK")
        see(all("label BEGINSWITH 'lundi, ' AND label CONTAINS %@", "800").firstMatch, "1 800 on Monday")
        tap("Annuler")
        gone(all("label BEGINSWITH 'lundi, 1' AND label CONTAINS %@", "800").firstMatch, "1 800")
    }

    /// Every tool opens, shows its title and closes.
    func testEveryToolOpensAndCloses() {
        let tools = ["Finir ma journée", "Ma semaine", "Cap", "Fêtes", "Petit-déj habituel", "Point physique", "Marmites",
                     "À nommer", "Ma balance", "Bilan complet"]
        for name in tools {
            let tile = app.buttons[name]
            scrollTo(tile, name)
            tap(tile, name)
            see(element(name.uppercased()), "\(name) open")
            tap("Fermer")
            gone(element(name.uppercased()), "\(name)")
        }
    }

    /// Every page of Profil opens and comes back.
    func testEveryProfilePageOpensAndComesBack() {
        tab("Profil")
        let pages: [(String, [String])] = [("Compte", []), ("Intégrations", ["Apple Santé", "Synchronisation serveur"]),
                                           ("Aliments et recettes", []), ("Données", ["Exporter mes données"]), ("À propos", [])]
        for (page, inner) in pages {
            scrollTo(app.buttons[page], page)
            tap(app.buttons[page], page)
            see(app.navigationBars[page], page)
            for name in inner {
                tap(app.buttons[name], name)
                gone(app.navigationBars[page], page)
                app.navigationBars.buttons.firstMatch.tap()
                see(app.navigationBars[page], "back on \(page)")
            }
            app.navigationBars.buttons.firstMatch.tap()
            see(element("PROFIL"), "back on Profil")
        }
    }

    func testChartsOpenAndComeBack() {
        for card in ["Dépense, 7 derniers jours", "Poids tendance, 7 derniers jours", "Objectif, ", "Bilan énergétique, 7 derniers jours"] {
            let tile = element(startingWith: card)
            scrollTo(tile, card)
            tap(tile, card)
            tap("Comprendre cet écran")
            tap("Fermer")
            app.navigationBars.buttons.firstMatch.tap()
            see(element("ACCUEIL"), "back on Accueil")
        }
    }
}

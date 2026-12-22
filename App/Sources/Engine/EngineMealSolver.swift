import Foundation

/// Finds the quantities of chosen foods that land on what is left of the day.
enum EngineMealSolver {
    struct Macros: Equatable, Sendable {
        var kcal = 0.0, carbs = 0.0, protein = 0.0, fat = 0.0

        static func + (l: Macros, r: Macros) -> Macros {
            Macros(kcal: l.kcal + r.kcal, carbs: l.carbs + r.carbs, protein: l.protein + r.protein, fat: l.fat + r.fat)
        }

        func scaled(_ f: Double) -> Macros {
            Macros(kcal: kcal * f, carbs: carbs * f, protein: protein * f, fat: fat * f)
        }
    }

    struct Food: Equatable, Sendable {
        var per100: Macros
        /// Quantity the user normally eats: the solver stays near it when several answers fit.
        var usual: Double
        var maximum: Double
        var step: Double
        var grams: Double
        /// Set by hand: the solver works around it.
        var isLocked = false
    }

    static func total(_ foods: [Food]) -> Macros {
        foods.reduce(Macros()) { $0 + $1.per100.scaled($1.grams / 100) }
    }

    /// Step and maximum for a food usually eaten in `usual` grams.
    static func food(per100: Macros, usual: Double) -> Food {
        let step: Double = usual <= 20 ? 1 : (usual <= 60 ? 5 : 10)
        let start = max(step, (usual / step).rounded() * step)
        // Oil, nuts and other dense foods must not be used to fill a big gap.
        let growth = per100.kcal >= 450 ? 2.0 : 2.5
        return Food(per100: per100, usual: start, maximum: max(start, (start * growth / step).rounded() * step),
                    step: step, grams: start)
    }

    /// Calories first, then protein (missing it costs more than exceeding it), then fat and carbs.
    static func cost(_ total: Macros, target: Macros) -> Double {
        func square(_ x: Double) -> Double { x * x }
        let protein = total.protein - target.protein
        return square((total.kcal - target.kcal) / 12)
            + square(protein / (protein < 0 ? 3 : 12))
            + square((total.fat - target.fat) / 5)
            + square((total.carbs - target.carbs) / 15)
    }

    /// Descent on one food, or two at once so that one can replace the other at equal calories.
    static func solve(_ input: [Food], target: Macros) -> [Food] {
        var foods = input
        let free = foods.indices.filter { !foods[$0].isLocked }
        guard !free.isEmpty else { return foods }
        for i in free { foods[i].grams = foods[i].usual }

        func habit(_ i: Int, _ grams: Double) -> Double {
            let x = (grams - foods[i].usual) / max(foods[i].usual * 0.5, 1)
            return 0.25 * x * x
        }
        struct Move { var index: Int; var delta: Double }
        let moves = free.flatMap { i in
            [1.0, 5, -1, -5].map { Move(index: i, delta: $0 * foods[i].step) }
        }
        var sum = total(foods)
        for _ in 0..<400 {
            let current = cost(sum, target: target)
            var best = -1e-9
            var choice: [Move] = []
            var choiceSum = sum
            func allowed(_ m: Move) -> Bool {
                let grams = foods[m.index].grams + m.delta
                return grams >= 0 && grams <= foods[m.index].maximum
            }
            func shift(_ m: Move) -> Double {
                let grams = foods[m.index].grams
                return habit(m.index, grams + m.delta) - habit(m.index, grams)
            }
            for (a, first) in moves.enumerated() where allowed(first) {
                let one = sum + foods[first.index].per100.scaled(first.delta / 100)
                let habitOne = shift(first)
                let gain = cost(one, target: target) - current + habitOne
                if gain < best { best = gain; choice = [first]; choiceSum = one }
                for second in moves[(a + 1)...] where second.index != first.index && allowed(second) {
                    let two = one + foods[second.index].per100.scaled(second.delta / 100)
                    let gain = cost(two, target: target) - current + habitOne + shift(second)
                    if gain < best { best = gain; choice = [first, second]; choiceSum = two }
                }
            }
            guard !choice.isEmpty else { break }
            for m in choice { foods[m.index].grams += m.delta }
            sum = choiceSum
        }
        return foods
    }
}

import Foundation

extension GameSession {
    var scoringSkills: Bool { skillsEnabled && mode == .freeRide && delivery == nil }

    func updateSkills(delta: Double, speed: Double, sliding: Bool, boosting: Bool,
                      closePass: Bool, collision: Bool) {
        guard scoringSkills else { return }
        let banked = chain.step(time: raceElapsed, dt: delta, speed: speed, sliding: sliding,
                                boosting: boosting, closePass: closePass, collision: collision)
        if skillBanner != chain.banner { skillBanner = chain.banner }
        guard banked > 0, let result = chain.banner else { return }
        let store = UserDefaults.standard
        let best = store.integer(forKey: "skills.best")
        if banked > best { store.set(banked, forKey: "skills.best") }
        store.set(store.integer(forKey: "skills.count") + 1, forKey: "skills.count")
        store.set(store.integer(forKey: "skills.credits") + result.payout, forKey: "skills.credits")
        earn(result.payout, reputation: min(35, banked / 30))
    }

    func clearSkills() {
        chain = SkillChain()
        if skillBanner != nil { skillBanner = nil }
    }
}

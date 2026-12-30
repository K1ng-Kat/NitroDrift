import Foundation

extension GameSession {
    func openDispatch() {
        guard phase == .driving, mode == .freeRide, raceResult == nil else { return }
        if !isPaused { togglePause() }
        dispatchOpen = true
    }

    func accept(_ job: DeliveryJob) {
        if phase == .dispatch { start(.freeRide) }
        guard phase == .driving, mode == .freeRide, delivery == nil else { return }
        clearSkills()
        delivery = DeliveryRun(job: job)
        dispatchOpen = false
        if isPaused { togglePause() }
        setMapOpen(false)
        refreshRoute()
        notice("Pick up at " + job.stops[0].name)
        feedback(.light)
    }

    func cancelDelivery() {
        guard delivery != nil else { return }
        delivery = nil
        refreshRoute()
        notice("Delivery cancelled")
    }

    func checkDelivery(x: Double, z: Double) {
        guard var current = delivery else { return }
        let job = current.job
        if !current.pickup, raceElapsed - current.began > Double(job.seconds) {
            delivery = nil
            refreshRoute()
            notice("Time up  •  " + job.name)
            return
        }
        let p = current.stop.point
        guard hypot(p.x - x, p.z - z) < 15 else { return }
        if current.pickup { current.began = raceElapsed }
        current.index += 1
        if current.index < job.stops.count {
            delivery = current
            notice(
                current.index == 1 ? "Collected  •  \(job.seconds) s to deliver" : "Next  •  " + current.stop.name,
                deliveryUpdate: true)
        } else {
            delivery = nil
            let time = raceElapsed - current.began
            let extra = job.service == .fragile ? current.clean : time <= Double(job.fastTime)
            let previous = deliveryRecords[job.id]
            deliveryRecords[job.id] = DeliveryRecord(
                best: min(time, previous?.best ?? .infinity),
                deliveries: (previous?.deliveries ?? 0) + 1,
                bonusEarned: extra || previous?.bonusEarned == true)
            if let data = try? JSONEncoder().encode(deliveryRecords) {
                UserDefaults.standard.set(data, forKey: "dispatch.log.v1")
            }
            let pay = job.pay + (extra ? job.bonus : 0)
            earn(pay, reputation: extra ? 80 : 50)
            notice((extra ? "Delivered + bonus" : "Delivered") + "  •  +\(pay) CR", deliveryUpdate: true)
        }
        refreshRoute()
        feedback(.medium)
        if soundEnabled { AudioDirector.shared.play(.checkpoint) }
    }
}

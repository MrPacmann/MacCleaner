import AppKit

// MARK: - Стили анимированной иконки меню-бара
//
// Каждая иконка рисуется вектором на прозрачном фоне в template-режиме
// (macOS сама красит в чёрный/белый под тему меню-бара).
// Скорость анимации зависит от загрузки CPU — как в RunCat.

enum MenuBarIconStyle: String, CaseIterable, Identifiable {
    case trash, rotor, coffee, drop, newton, sheep, radiation
    case equalizer, fan, battery, pulse, hourglass, rocket, cat, flame, satellite, rain
    case bee, beeLoop

    var id: String { rawValue }
    var titleKey: String { "mbicon." + rawValue }

    static let iconSize: CGFloat = 22

    /// Кадр анимации. t — секунды с момента старта, cpu — загрузка 0…1,
    /// battery — заряд Мака в % (-1 — нет батареи), charging — идёт зарядка
    func image(t: TimeInterval, cpu: Double, battery: Int = -1, charging: Bool = false) -> NSImage {
        switch self {
        case .trash:
            // Покачивание: чем выше загрузка — тем быстрее и размашистее
            let freq = 0.5 + cpu * 3.0
            let amp = 6.0 + cpu * 8.0
            let angle = sin(2 * .pi * freq * t) * amp
            return Self.rotated(Self.trashBase, degrees: angle)
        case .rotor:
            return rotorImage(t: t, cpu: cpu)
        case .coffee:
            return coffeeImage(t: t, cpu: cpu)
        case .drop:
            return dropImage(t: t, cpu: cpu)
        case .newton:
            return newtonImage(t: t, cpu: cpu)
        case .sheep:
            return sheepImage(t: t, cpu: cpu)
        case .radiation:
            return radiationImage(t: t, cpu: cpu)
        case .equalizer:
            return equalizerImage(t: t, cpu: cpu)
        case .fan:
            return fanImage(t: t, cpu: cpu)
        case .battery:
            return batteryImage(t: t, level: battery, charging: charging)
        case .pulse:
            return pulseImage(t: t, cpu: cpu)
        case .hourglass:
            return hourglassImage(t: t)
        case .rocket:
            return rocketImage(t: t, cpu: cpu)
        case .cat:
            return catImage(t: t)
        case .flame:
            return flameImage(t: t)
        case .satellite:
            return satelliteImage(t: t, cpu: cpu)
        case .rain:
            return rainImage(t: t, cpu: cpu)
        case .bee:
            return beeImage(t: t, cpu: cpu)
        case .beeLoop:
            return beeLoopImage(t: t, cpu: cpu)
        }
    }

    // MARK: Общий рендер кадра

    private static func render(_ draw: @escaping (CGFloat) -> Void) -> NSImage {
        let img = NSImage(size: NSSize(width: iconSize, height: iconSize), flipped: false) { rect in
            NSColor.black.setFill()
            NSColor.black.setStroke()
            draw(rect.width / 22.0)   // s — масштаб от базовой сетки 22
            return true
        }
        img.isTemplate = true
        return img
    }

    /// Поворот готовой иконки на угол
    static func rotated(_ image: NSImage, degrees: CGFloat) -> NSImage {
        let size = image.size
        let out = NSImage(size: size, flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current else { return false }
            ctx.imageInterpolation = .high
            let tr = NSAffineTransform()
            tr.translateX(by: rect.midX, yBy: rect.midY)
            tr.rotate(byDegrees: degrees)
            tr.translateX(by: -rect.midX, yBy: -rect.midY)
            tr.concat()
            image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
        out.isTemplate = true
        return out
    }

    // MARK: Мусорка (базовый глиф, качается через rotated)

    static let trashBase: NSImage = {
        let img = NSImage(size: NSSize(width: iconSize, height: iconSize), flipped: false) { rect in
            NSColor.black.setFill()
            let s = rect.width / 22.0
            // Ручка крышки
            NSBezierPath(roundedRect: NSRect(x: 9 * s, y: 17.6 * s, width: 4 * s, height: 1.8 * s),
                         xRadius: 0.9 * s, yRadius: 0.9 * s).fill()
            // Крышка
            NSBezierPath(roundedRect: NSRect(x: 4 * s, y: 15 * s, width: 14 * s, height: 1.8 * s),
                         xRadius: 0.9 * s, yRadius: 0.9 * s).fill()
            // Корпус: трапеция со скруглённым низом
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 5.5 * s, y: 13.5 * s))
            body.line(to: NSPoint(x: 16.5 * s, y: 13.5 * s))
            body.line(to: NSPoint(x: 15.3 * s, y: 4.5 * s))
            body.curve(to: NSPoint(x: 13.3 * s, y: 3 * s),
                       controlPoint1: NSPoint(x: 15.1 * s, y: 3.2 * s),
                       controlPoint2: NSPoint(x: 14.5 * s, y: 3 * s))
            body.line(to: NSPoint(x: 8.7 * s, y: 3 * s))
            body.curve(to: NSPoint(x: 6.7 * s, y: 4.5 * s),
                       controlPoint1: NSPoint(x: 7.5 * s, y: 3 * s),
                       controlPoint2: NSPoint(x: 6.9 * s, y: 3.2 * s))
            body.close()
            // Прорези (even-odd)
            for cx in [8.6, 11.0, 13.4] {
                body.append(NSBezierPath(roundedRect: NSRect(x: (cx - 0.6) * s, y: 5.5 * s,
                                                             width: 1.2 * s, height: 6.5 * s),
                                         xRadius: 0.6 * s, yRadius: 0.6 * s))
            }
            body.windingRule = .evenOdd
            body.fill()
            return true
        }
        img.isTemplate = true
        return img
    }()

    // MARK: Ротор двигателя Ванкеля — треугольный ротор в корпусе, вращается

    private func rotorImage(t: TimeInterval, cpu: Double) -> NSImage {
        let theta = 2 * .pi * (0.4 + cpu * 3.0) * t
        return Self.render { s in
            let cx = 11 * s, cy = 10.5 * s
            // Корпус: округлая «капсула» (эпитрохоида в миниатюре)
            let housing = NSBezierPath(ovalIn: NSRect(x: 2.5 * s, y: 2.5 * s,
                                                      width: 17 * s, height: 16 * s))
            housing.lineWidth = 1.3 * s
            housing.stroke()
            // Ротор: треугольник с выпуклыми гранями
            let r = 5.2 * s
            var pts: [NSPoint] = []
            for i in 0..<3 {
                let a = theta + Double(i) * 2 * Double.pi / 3
                pts.append(NSPoint(x: cx + r * CGFloat(cos(a)), y: cy + r * CGFloat(sin(a))))
            }
            let rotor = NSBezierPath()
            rotor.move(to: pts[0])
            for i in 0..<3 {
                let p1 = pts[i], p2 = pts[(i + 1) % 3]
                let mid = NSPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
                let out = NSPoint(x: cx + (mid.x - cx) * 1.5, y: cy + (mid.y - cy) * 1.5)
                rotor.curve(to: p2, controlPoint1: out, controlPoint2: out)
            }
            rotor.close()
            // Центральная шестерня (дырка)
            rotor.append(NSBezierPath(ovalIn: NSRect(x: cx - 1.4 * s, y: cy - 1.4 * s,
                                                     width: 2.8 * s, height: 2.8 * s)))
            rotor.windingRule = .evenOdd
            rotor.fill()
        }
    }

    // MARK: Кофе — чашка с поднимающимся паром

    private func coffeeImage(t: TimeInterval, cpu: Double) -> NSImage {
        let f = 0.5 + cpu * 2.0
        return Self.render { s in
            // Чашка: корпус-трапеция со скруглённым низом
            let cup = NSBezierPath()
            cup.move(to: NSPoint(x: 4.5 * s, y: 13.5 * s))
            cup.line(to: NSPoint(x: 13.5 * s, y: 13.5 * s))
            cup.line(to: NSPoint(x: 12.5 * s, y: 5 * s))
            cup.curve(to: NSPoint(x: 10.5 * s, y: 3.5 * s),
                      controlPoint1: NSPoint(x: 12.3 * s, y: 3.9 * s),
                      controlPoint2: NSPoint(x: 11.5 * s, y: 3.5 * s))
            cup.line(to: NSPoint(x: 7.5 * s, y: 3.5 * s))
            cup.curve(to: NSPoint(x: 5.5 * s, y: 5 * s),
                      controlPoint1: NSPoint(x: 6.5 * s, y: 3.5 * s),
                      controlPoint2: NSPoint(x: 5.7 * s, y: 3.9 * s))
            cup.close()
            cup.fill()
            // Ручка — кольцо справа
            let handle = NSBezierPath(ovalIn: NSRect(x: 12.6 * s, y: 7.5 * s,
                                                     width: 4.6 * s, height: 4.6 * s))
            handle.append(NSBezierPath(ovalIn: NSRect(x: 13.7 * s, y: 8.6 * s,
                                                      width: 2.4 * s, height: 2.4 * s)))
            handle.windingRule = .evenOdd
            handle.fill()
            // Блюдце
            NSBezierPath(roundedRect: NSRect(x: 4.5 * s, y: 1.5 * s, width: 9 * s, height: 1 * s),
                         xRadius: 0.5 * s, yRadius: 0.5 * s).fill()
            // Пар: две волны, поднимаются и тают; скорость — от CPU
            for i in 0..<2 {
                let x = (7.5 + CGFloat(i) * 3.0) * s
                let phase = (t * f + Double(i) * 0.5).truncatingRemainder(dividingBy: 1)
                let dy = CGFloat(phase) * 2.2 * s
                let alpha = CGFloat(1.0 - phase)
                let steam = NSBezierPath()
                steam.move(to: NSPoint(x: x, y: 15 * s + dy))
                steam.curve(to: NSPoint(x: x, y: 20 * s + dy),
                            controlPoint1: NSPoint(x: x - 1.5 * s, y: 16.5 * s + dy),
                            controlPoint2: NSPoint(x: x + 1.5 * s, y: 18.5 * s + dy))
                NSColor.black.withAlphaComponent(alpha).setStroke()
                steam.lineWidth = 1.1 * s
                steam.lineCapStyle = .round
                steam.stroke()
            }
        }
    }

    // MARK: Капля — падает вниз и растекается

    private func dropImage(t: TimeInterval, cpu: Double) -> NSImage {
        let period = 1.0 / (0.6 + cpu * 2.4)
        let phase = t.truncatingRemainder(dividingBy: period) / period   // 0…1
        return Self.render { s in
            if phase < 0.85 {
                // Падение с ускорением: от верха до низа
                let fall = phase / 0.85
                let y = (19.0 - 14.0 * fall * fall) * s
                Self.dropPath(cx: 11 * s, cy: y, s: s).fill()
            } else {
                // Всплеск: эллипс растёт и тает
                let p = (phase - 0.85) / 0.15
                let w = (2 + p * 9) * s
                NSColor.black.withAlphaComponent(CGFloat(1 - p)).setFill()
                NSBezierPath(ovalIn: NSRect(x: 11 * s - w / 2, y: 2.2 * s,
                                            width: w, height: 1.7 * s)).fill()
            }
        }
    }

    /// Глиф капли: кончик сверху, круглое донышко
    private static func dropPath(cx: CGFloat, cy: CGFloat, s: CGFloat) -> NSBezierPath {
        let p = NSBezierPath()
        p.move(to: NSPoint(x: cx, y: cy + 3.4 * s))
        p.curve(to: NSPoint(x: cx + 2.7 * s, y: cy - 1.0 * s),
                controlPoint1: NSPoint(x: cx + 1.9 * s, y: cy + 1.7 * s),
                controlPoint2: NSPoint(x: cx + 2.7 * s, y: cy + 0.5 * s))
        p.curve(to: NSPoint(x: cx - 2.7 * s, y: cy - 1.0 * s),
                controlPoint1: NSPoint(x: cx + 2.7 * s, y: cy - 3.5 * s),
                controlPoint2: NSPoint(x: cx - 2.7 * s, y: cy - 3.5 * s))
        p.curve(to: NSPoint(x: cx, y: cy + 3.4 * s),
                controlPoint1: NSPoint(x: cx - 2.7 * s, y: cy + 0.5 * s),
                controlPoint2: NSPoint(x: cx - 1.9 * s, y: cy + 1.7 * s))
        p.close()
        return p
    }

    // MARK: Овечка — бежит и перепрыгивает через забор

    private func sheepImage(t: TimeInterval, cpu: Double) -> NSImage {
        let period = 1.0 / (0.45 + cpu * 2.0)
        let p = t.truncatingRemainder(dividingBy: period) / period   // 0…1
        return Self.render { s in
            // Забор: две стойки и перекладина
            NSBezierPath(rect: NSRect(x: 9.6 * s, y: 3 * s, width: 1.0 * s, height: 6.5 * s)).fill()
            NSBezierPath(rect: NSRect(x: 12.4 * s, y: 3 * s, width: 1.0 * s, height: 6.5 * s)).fill()
            NSBezierPath(rect: NSRect(x: 8.8 * s, y: 8.2 * s, width: 5.4 * s, height: 1.2 * s)).fill()
            // Бег слева направо по кругу
            let x = (-2 + p * 26) * s
            // Прыжок дугой в районе забора
            var y = 7.0 * s
            let xu = Double(x / s)
            let jStart = 7.0, jEnd = 14.5
            let jumping = xu > jStart && xu < jEnd
            if jumping {
                let jp = (xu - jStart) / (jEnd - jStart)
                y += CGFloat(sin(.pi * jp)) * 6.0 * s
            }
            // Тело — облачко из трёх кругов
            for (dx, dy, r) in [(-1.8, 0.0, 2.0), (0.0, 0.9, 2.3), (1.8, 0.0, 2.0)] {
                let rr = CGFloat(r) * s
                NSBezierPath(ovalIn: NSRect(x: x + CGFloat(dx) * s - rr,
                                            y: y + CGFloat(dy) * s - rr,
                                            width: rr * 2, height: rr * 2)).fill()
            }
            // Голова спереди (по направлению бега)
            NSBezierPath(ovalIn: NSRect(x: x + 3.0 * s - 1.3 * s, y: y + 0.7 * s - 1.3 * s,
                                        width: 2.6 * s, height: 2.6 * s)).fill()
            // Ноги — только на земле; в прыжке поджаты
            if !jumping {
                NSBezierPath(rect: NSRect(x: x - 1.6 * s, y: y - 4.2 * s,
                                          width: 0.9 * s, height: 2.6 * s)).fill()
                NSBezierPath(rect: NSRect(x: x + 0.7 * s, y: y - 4.2 * s,
                                          width: 0.9 * s, height: 2.6 * s)).fill()
            }
        }
    }

    // MARK: Радиация — трефоил вращается

    private func radiationImage(t: TimeInterval, cpu: Double) -> NSImage {
        let theta = 360.0 * (0.3 + cpu * 2.7) * t
        return Self.render { s in
            let c = NSPoint(x: 11 * s, y: 11 * s)
            let r0 = 3.2 * s, r1 = 8.8 * s
            for i in 0..<3 {
                let center = 90.0 + Double(i) * 120.0 + theta
                let a0 = center - 30, a1 = center + 30
                let blade = NSBezierPath()
                blade.move(to: Self.polar(c, r0, a0))
                blade.line(to: Self.polar(c, r1, a0))
                blade.appendArc(withCenter: c, radius: r1, startAngle: a0, endAngle: a1)
                blade.line(to: Self.polar(c, r0, a1))
                blade.appendArc(withCenter: c, radius: r0, startAngle: a1, endAngle: a0, clockwise: true)
                blade.close()
                blade.fill()
            }
            // Центральный круг
            NSBezierPath(ovalIn: NSRect(x: c.x - 2 * s, y: c.y - 2 * s,
                                        width: 4 * s, height: 4 * s)).fill()
        }
    }

    /// Точка на окружности: угол в градусах, 0° — вправо, против часовой
    private static func polar(_ c: NSPoint, _ r: CGFloat, _ deg: Double) -> NSPoint {
        let a = deg * .pi / 180
        return NSPoint(x: c.x + r * CGFloat(cos(a)), y: c.y + r * CGFloat(sin(a)))
    }

    // MARK: Маятник Ньютона — крайние шары качаются по очереди

    private func newtonImage(t: TimeInterval, cpu: Double) -> NSImage {
        let w = 2 * .pi * (0.5 + cpu * 2.0)
        let aL = 0.65 * max(0, sin(w * t))
        let aR = 0.65 * max(0, -sin(w * t))
        return Self.render { s in
            // Верхняя перекладина
            NSBezierPath(roundedRect: NSRect(x: 3.5 * s, y: 18 * s, width: 15 * s, height: 1.1 * s),
                         xRadius: 0.55 * s, yRadius: 0.55 * s).fill()
            let r = 1.55 * s
            let len = 8.5 * s
            for i in 0..<5 {
                let px = (4.7 + CGFloat(i) * 3.1) * s
                let py = 18 * s
                let angle: CGFloat = i == 0 ? -aL : (i == 4 ? aR : 0)
                let bx = px + len * sin(angle)
                let by = py - len * cos(angle)
                let string = NSBezierPath()
                string.move(to: NSPoint(x: px, y: py))
                string.line(to: NSPoint(x: bx, y: by))
                string.lineWidth = 0.8 * s
                string.stroke()
                NSBezierPath(ovalIn: NSRect(x: bx - r, y: by - r,
                                            width: 2 * r, height: 2 * r)).fill()
            }
        }
    }

    // MARK: Эквалайзер — столбики прыгают в такт загрузке CPU

    private func equalizerImage(t: TimeInterval, cpu: Double) -> NSImage {
        let amp = 0.25 + cpu * 0.75
        return Self.render { s in
            for i in 0..<4 {
                let x = (4.6 + CGFloat(i) * 4.3) * s
                let f = 0.7 + 0.35 * Double(i)
                let wave = 0.5 + 0.5 * sin(2 * .pi * f * t + Double(i) * 1.7)
                let h = (3.0 + 10.0 * amp * wave) * s
                NSBezierPath(roundedRect: NSRect(x: x - 1.1 * s, y: 4 * s,
                                                 width: 2.2 * s, height: h),
                             xRadius: 1.0 * s, yRadius: 1.0 * s).fill()
            }
        }
    }

    // MARK: Вентилятор — крутится тем быстрее, чем выше нагрузка

    private func fanImage(t: TimeInterval, cpu: Double) -> NSImage {
        let theta = 2 * .pi * (0.25 + cpu * 4.0) * t
        return Self.render { s in
            let c = NSPoint(x: 11 * s, y: 11 * s)
            let ring = NSBezierPath(ovalIn: NSRect(x: 3 * s, y: 3 * s, width: 16 * s, height: 16 * s))
            ring.lineWidth = 1.2 * s
            ring.stroke()
            for i in 0..<4 {
                let a = theta + Double(i) * .pi / 2
                let blade = NSBezierPath()
                blade.move(to: c)
                let p1 = NSPoint(x: c.x + 6.5 * s * CGFloat(cos(a + 0.55)),
                                 y: c.y + 6.5 * s * CGFloat(sin(a + 0.55)))
                let p2 = NSPoint(x: c.x + 6.5 * s * CGFloat(cos(a + 1.15)),
                                 y: c.y + 6.5 * s * CGFloat(sin(a + 1.15)))
                blade.curve(to: p1,
                            controlPoint1: NSPoint(x: c.x + 3.5 * s * CGFloat(cos(a + 0.3)),
                                                   y: c.y + 3.5 * s * CGFloat(sin(a + 0.3))),
                            controlPoint2: p1)
                blade.line(to: p2)
                blade.curve(to: c,
                            controlPoint1: NSPoint(x: c.x + 3.5 * s * CGFloat(cos(a + 0.85)),
                                                   y: c.y + 3.5 * s * CGFloat(sin(a + 0.85))),
                            controlPoint2: c)
                blade.close()
                blade.fill()
            }
            NSBezierPath(ovalIn: NSRect(x: c.x - 1.5 * s, y: c.y - 1.5 * s,
                                        width: 3 * s, height: 3 * s)).fill()
        }
    }

    // MARK: Батарея — заливка повторяет реальный заряд Мака

    private func batteryImage(t: TimeInterval, level: Int, charging: Bool) -> NSImage {
        let lv = level >= 0 ? CGFloat(level) / 100.0 : 0.75
        // На зарядке заливка мягко пульсирует
        let flick: CGFloat = charging ? (0.7 + 0.3 * (0.5 + 0.5 * sin(2 * .pi * 1.5 * t))) : 1.0
        return Self.render { s in
            let body = NSBezierPath(roundedRect: NSRect(x: 3.5 * s, y: 7 * s,
                                                        width: 14 * s, height: 8 * s),
                                    xRadius: 2.2 * s, yRadius: 2.2 * s)
            body.lineWidth = 1.3 * s
            body.stroke()
            // Контакт справа
            NSBezierPath(roundedRect: NSRect(x: 18.2 * s, y: 9.6 * s,
                                             width: 1.7 * s, height: 2.8 * s),
                         xRadius: 0.85 * s, yRadius: 0.85 * s).fill()
            // Уровень заряда
            let innerW = max(0, 11 * s * lv)
            if innerW > 0.4 * s {
                NSColor.black.withAlphaComponent(flick).setFill()
                NSBezierPath(roundedRect: NSRect(x: 5 * s, y: 8.5 * s,
                                                 width: innerW, height: 5 * s),
                             xRadius: 1.4 * s, yRadius: 1.4 * s).fill()
                NSColor.black.setFill()
            }
        }
    }

    // MARK: Пульс — линия кардиограммы, пик бьётся чаще под нагрузкой

    private func pulseImage(t: TimeInterval, cpu: Double) -> NSImage {
        let bpm = 0.55 + cpu * 2.4
        let period = 1.0 / bpm
        let phase = t.truncatingRemainder(dividingBy: period) / period
        return Self.render { s in
            let y0 = 11.0 * s
            let spikeX = (2.0 + 18.0 * phase) * s
            let path = NSBezierPath()
            path.move(to: NSPoint(x: 3 * s, y: y0))
            var x = 3.0
            while x <= 19.0 {
                let px = CGFloat(x) * s
                let d = Double((px - spikeX) / s)
                var y = Double(y0 / s)
                if d > -3, d < 3 {
                    if d < -1.2 { y += 1.2 * (d + 3) / 1.8 }
                    else if d < 0 { y += 1.2 + 5.2 * (d + 1.2) / 1.2 }
                    else if d < 0.8 { y += 6.4 - 9.4 * (d / 0.8) }
                    else { y += -3 + 3 * (d - 0.8) / 2.2 }
                }
                path.line(to: NSPoint(x: px, y: CGFloat(y) * s))
                x += 0.4
            }
            path.lineWidth = 1.2 * s
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            path.stroke()
        }
    }

    // MARK: Песочные часы — песок пересыпается, потом часы переворачиваются

    private func hourglassImage(t: TimeInterval) -> NSImage {
        let cycle = 24.0
        let p = t.truncatingRemainder(dividingBy: cycle) / cycle   // 0…1
        let img = Self.render { s in
            // Полуширина сосуда на высоте y (верх: основание y=19, апекс y=11)
            func hwTop(_ y: Double) -> Double { 5.5 * (y - 11) / 8 }
            // (низ: апекс y=11, основание y=3)
            func hwBot(_ y: Double) -> Double { 5.5 * (11 - y) / 8 }
            // Контур
            let top = NSBezierPath()
            top.move(to: NSPoint(x: 5.5 * s, y: 19 * s))
            top.line(to: NSPoint(x: 16.5 * s, y: 19 * s))
            top.line(to: NSPoint(x: 11 * s, y: 11 * s))
            top.close()
            top.lineWidth = 1.1 * s
            top.stroke()
            let bot = NSBezierPath()
            bot.move(to: NSPoint(x: 11 * s, y: 11 * s))
            bot.line(to: NSPoint(x: 5.5 * s, y: 3 * s))
            bot.line(to: NSPoint(x: 16.5 * s, y: 3 * s))
            bot.close()
            bot.lineWidth = 1.1 * s
            bot.stroke()
            // Песок сверху: поверхность опускается от 18.5 к 11.5
            let surfTop = 18.5 - 6.8 * p
            if surfTop > 11.8 {
                let sandT = NSBezierPath()
                sandT.move(to: NSPoint(x: CGFloat(11 - hwTop(surfTop)) * s, y: CGFloat(surfTop) * s))
                sandT.line(to: NSPoint(x: CGFloat(11 + hwTop(surfTop)) * s, y: CGFloat(surfTop) * s))
                sandT.line(to: NSPoint(x: CGFloat(11 + hwTop(18.5)) * s, y: 18.5 * s))
                sandT.line(to: NSPoint(x: CGFloat(11 - hwTop(18.5)) * s, y: 18.5 * s))
                sandT.close()
                sandT.fill()
            }
            // Песок снизу: растёт от 3.6 к 10.2
            let surfBot = 3.6 + 6.6 * p
            let sandB = NSBezierPath()
            sandB.move(to: NSPoint(x: CGFloat(11 - hwBot(3.6)) * s, y: 3.6 * s))
            sandB.line(to: NSPoint(x: CGFloat(11 + hwBot(3.6)) * s, y: 3.6 * s))
            sandB.line(to: NSPoint(x: CGFloat(11 + hwBot(surfBot)) * s, y: CGFloat(surfBot) * s))
            sandB.line(to: NSPoint(x: CGFloat(11 - hwBot(surfBot)) * s, y: CGFloat(surfBot) * s))
            sandB.close()
            sandB.fill()
            // Струйка, пока есть что сыпать
            if p < 0.93 {
                NSBezierPath(rect: NSRect(x: 10.6 * s, y: CGFloat(surfBot) * s,
                                          width: 0.8 * s,
                                          height: max(0.5 * s, CGFloat(surfTop - surfBot) * s))).fill()
            }
        }
        // В конце цикла — переворот
        if p > 0.94 {
            return Self.rotated(img, degrees: 180 * (p - 0.94) / 0.06)
        }
        return img
    }

    // MARK: Ракета — покачивается, пламя мерцает

    private func rocketImage(t: TimeInterval, cpu: Double) -> NSImage {
        let sway = sin(2 * .pi * 0.6 * t) * 4
        let img = Self.render { s in
            // Корпус с иллюминатором (even-odd)
            let body = NSBezierPath()
            body.move(to: NSPoint(x: 11 * s, y: 20 * s))
            body.curve(to: NSPoint(x: 14 * s, y: 9 * s),
                       controlPoint1: NSPoint(x: 13.8 * s, y: 17 * s),
                       controlPoint2: NSPoint(x: 14 * s, y: 13 * s))
            body.line(to: NSPoint(x: 8 * s, y: 9 * s))
            body.curve(to: NSPoint(x: 11 * s, y: 20 * s),
                       controlPoint1: NSPoint(x: 8 * s, y: 13 * s),
                       controlPoint2: NSPoint(x: 8.2 * s, y: 17 * s))
            body.close()
            body.append(NSBezierPath(ovalIn: NSRect(x: 9.9 * s, y: 13.2 * s,
                                                    width: 2.2 * s, height: 2.2 * s)))
            body.windingRule = .evenOdd
            body.fill()
            // Крылья
            let wingL = NSBezierPath()
            wingL.move(to: NSPoint(x: 8.3 * s, y: 11.5 * s))
            wingL.line(to: NSPoint(x: 5.3 * s, y: 5.5 * s))
            wingL.line(to: NSPoint(x: 8.3 * s, y: 6.5 * s))
            wingL.close()
            wingL.fill()
            let wingR = NSBezierPath()
            wingR.move(to: NSPoint(x: 13.7 * s, y: 11.5 * s))
            wingR.line(to: NSPoint(x: 16.7 * s, y: 5.5 * s))
            wingR.line(to: NSPoint(x: 13.7 * s, y: 6.5 * s))
            wingR.close()
            wingR.fill()
            // Пламя: высота и прозрачность дрожат, чаще под нагрузкой
            let fl = 2.2 + 1.4 * (0.5 + 0.5 * sin(2 * .pi * (3 + cpu * 6) * t))
            let flame = NSBezierPath()
            flame.move(to: NSPoint(x: 9.3 * s, y: 8.4 * s))
            flame.line(to: NSPoint(x: 12.7 * s, y: 8.4 * s))
            flame.line(to: NSPoint(x: 11 * s, y: CGFloat(8.4) * s - fl * s))
            flame.close()
            NSColor.black.withAlphaComponent(0.65 + 0.35 * sin(2 * .pi * 2.1 * t)).setFill()
            flame.fill()
            NSColor.black.setFill()
        }
        return Self.rotated(img, degrees: sway)
    }

    // MARK: Котик — моргает, изредка зевает

    private func catImage(t: TimeInterval) -> NSImage {
        let blinkPhase = t.truncatingRemainder(dividingBy: 4.0)
        let blinking = blinkPhase > 3.8
        let yawnPhase = t.truncatingRemainder(dividingBy: 14.0)
        let yawn: CGFloat = yawnPhase > 12.5 ? min(1, (yawnPhase - 12.5) / 0.5) : 0
        return Self.render { s in
            let face = NSBezierPath()
            // Голова
            face.append(NSBezierPath(ovalIn: NSRect(x: 5 * s, y: 4 * s,
                                                    width: 12 * s, height: 11 * s)))
            // Уши
            let earL = NSBezierPath()
            earL.move(to: NSPoint(x: 5.6 * s, y: 12.5 * s))
            earL.line(to: NSPoint(x: 6.6 * s, y: 19 * s))
            earL.line(to: NSPoint(x: 10.2 * s, y: 14.2 * s))
            earL.close()
            face.append(earL)
            let earR = NSBezierPath()
            earR.move(to: NSPoint(x: 16.4 * s, y: 12.5 * s))
            earR.line(to: NSPoint(x: 15.4 * s, y: 19 * s))
            earR.line(to: NSPoint(x: 11.8 * s, y: 14.2 * s))
            earR.close()
            face.append(earR)
            // Глаза (прорези): открытые — кружки, моргание — щёлочки
            if blinking {
                face.append(NSBezierPath(roundedRect: NSRect(x: 7.8 * s, y: 9.4 * s,
                                                             width: 1.8 * s, height: 0.55 * s),
                                         xRadius: 0.27 * s, yRadius: 0.27 * s))
                face.append(NSBezierPath(roundedRect: NSRect(x: 12.4 * s, y: 9.4 * s,
                                                             width: 1.8 * s, height: 0.55 * s),
                                         xRadius: 0.27 * s, yRadius: 0.27 * s))
            } else {
                face.append(NSBezierPath(ovalIn: NSRect(x: 8 * s, y: 8.7 * s,
                                                        width: 1.4 * s, height: 1.9 * s)))
                face.append(NSBezierPath(ovalIn: NSRect(x: 12.6 * s, y: 8.7 * s,
                                                        width: 1.4 * s, height: 1.9 * s)))
            }
            // Зевок: рот открывается
            if yawn > 0 {
                face.append(NSBezierPath(ovalIn: NSRect(x: 9.8 * s, y: (4.9 - 1.3 * yawn) * s,
                                                        width: 2.4 * s,
                                                        height: (0.9 + 2.4 * yawn) * s)))
            }
            face.windingRule = .evenOdd
            face.fill()
        }
    }

    // MARK: Огонёк — мягко мерцающее пламя свечи

    private func flameImage(t: TimeInterval) -> NSImage {
        let fl1 = sin(2 * .pi * 2.3 * t)
        let fl2 = sin(2 * .pi * 3.1 * t + 1.3)
        return Self.render { s in
            let sway = 0.5 * fl1 * s
            let tipY = (19.3 + 0.8 * fl2) * s
            let outer = NSBezierPath()
            outer.move(to: NSPoint(x: 11 * s + sway * 0.6, y: tipY))
            outer.curve(to: NSPoint(x: 17.3 * s, y: 9.5 * s),
                        controlPoint1: NSPoint(x: 16.2 * s, y: 15.5 * s),
                        controlPoint2: NSPoint(x: 18 * s, y: 12.5 * s))
            outer.curve(to: NSPoint(x: 11 * s, y: 2.8 * s),
                        controlPoint1: NSPoint(x: 16.8 * s, y: 5.5 * s),
                        controlPoint2: NSPoint(x: 14.5 * s, y: 2.8 * s))
            outer.curve(to: NSPoint(x: 4.7 * s, y: 9.5 * s),
                        controlPoint1: NSPoint(x: 7.5 * s, y: 2.8 * s),
                        controlPoint2: NSPoint(x: 5.2 * s, y: 5.5 * s))
            outer.curve(to: NSPoint(x: 11 * s + sway * 0.6, y: tipY),
                        controlPoint1: NSPoint(x: 4 * s, y: 12.5 * s),
                        controlPoint2: NSPoint(x: 5.8 * s, y: 15.5 * s))
            outer.close()
            // Сердцевина — прорезь-капля
            outer.append(Self.dropPath(cx: 11 * s + sway, cy: 8.3 * s, s: s))
            outer.windingRule = .evenOdd
            outer.fill()
        }
    }

    // MARK: Спутник — летит по орбите вокруг планеты, мигает маячком

    private func satelliteImage(t: TimeInterval, cpu: Double) -> NSImage {
        let theta = 2 * .pi * (0.25 + cpu * 1.5) * t
        return Self.render { s in
            // Планета
            NSBezierPath(ovalIn: NSRect(x: 3 * s, y: 3 * s, width: 7 * s, height: 7 * s)).fill()
            // Орбита
            let orbit = NSBezierPath(ovalIn: NSRect(x: 1.5 * s, y: 5.5 * s,
                                                    width: 19 * s, height: 11 * s))
            orbit.lineWidth = 0.7 * s
            orbit.stroke()
            // Спутник на орбите
            let cx = 11 * s, cy = 11 * s, rx = 9.5 * s, ry = 5.5 * s
            let px = cx + rx * CGFloat(cos(theta))
            let py = cy + ry * CGFloat(sin(theta))
            NSBezierPath(rect: NSRect(x: px - 1.1 * s, y: py - 1.1 * s,
                                      width: 2.2 * s, height: 2.2 * s)).fill()
            NSBezierPath(rect: NSRect(x: px - 3.3 * s, y: py - 0.5 * s,
                                      width: 1.6 * s, height: 1.0 * s)).fill()
            NSBezierPath(rect: NSRect(x: px + 1.7 * s, y: py - 0.5 * s,
                                      width: 1.6 * s, height: 1.0 * s)).fill()
            // Маячок
            let blink: CGFloat = sin(2 * .pi * 1.2 * t) > 0 ? 1.0 : 0.25
            NSColor.black.withAlphaComponent(blink).setFill()
            NSBezierPath(ovalIn: NSRect(x: px - 0.5 * s, y: py + 1.7 * s,
                                        width: 1.0 * s, height: 1.0 * s)).fill()
            NSColor.black.setFill()
        }
    }

    // MARK: Дождик — капли падают в стакан, вода поднимается и «выливается»

    private func rainImage(t: TimeInterval, cpu: Double) -> NSImage {
        let fillCycle = 45.0
        let level = t.truncatingRemainder(dividingBy: fillCycle) / fillCycle   // 0…1
        return Self.render { s in
            // Стакан (трапеция, контур)
            let glass = NSBezierPath()
            glass.move(to: NSPoint(x: 6 * s, y: 13 * s))
            glass.line(to: NSPoint(x: 16 * s, y: 13 * s))
            glass.line(to: NSPoint(x: 14.8 * s, y: 3.5 * s))
            glass.line(to: NSPoint(x: 7.2 * s, y: 3.5 * s))
            glass.close()
            glass.lineWidth = 1.1 * s
            glass.stroke()
            // Вода: поднимается от 4.4 к 11.8, потом цикл «выливается»
            func leftAt(_ y: Double) -> Double { 7.35 - (y - 3.5) * (1.2 / 9.5) }
            let y0 = 4.4, y1 = 4.4 + 7.4 * level
            let water = NSBezierPath()
            water.move(to: NSPoint(x: CGFloat(leftAt(y0)) * s, y: CGFloat(y0) * s))
            water.line(to: NSPoint(x: CGFloat(22 - leftAt(y0)) * s, y: CGFloat(y0) * s))
            water.line(to: NSPoint(x: CGFloat(22 - leftAt(y1)) * s, y: CGFloat(y1) * s))
            water.line(to: NSPoint(x: CGFloat(leftAt(y1)) * s, y: CGFloat(y1) * s))
            water.close()
            NSColor.black.withAlphaComponent(0.85).setFill()
            water.fill()
            NSColor.black.setFill()
            // Капли: три по очереди, скорость от CPU
            for i in 0..<3 {
                let ph = (t * (0.5 + cpu * 1.5) + Double(i) * 0.33).truncatingRemainder(dividingBy: 1)
                let x = (8 + CGFloat(i) * 3) * s
                let y = (20 - 6.5 * ph) * s
                NSBezierPath(roundedRect: NSRect(x: x - 0.55 * s, y: y,
                                                 width: 1.1 * s, height: 1.8 * s),
                             xRadius: 0.55 * s, yRadius: 0.55 * s).fill()
            }
        }
    }

    // MARK: Пчёлка — сидит и машет крылышками, скорость махания от CPU

    private func beeImage(t: TimeInterval, cpu: Double) -> NSImage {
        let flap = 0.4 + 0.6 * abs(sin(2 * Double.pi * (3 + cpu * 9) * t))
        let bob = 0.5 * sin(2 * Double.pi * (0.8 + cpu * 2) * t)
        return Self.render { s in
            let dy = CGFloat(bob) * s
            // Тело с полосками-прорезями (even-odd)
            let body = NSBezierPath(ovalIn: NSRect(x: 4.5 * s, y: 5 * s + dy, width: 12 * s, height: 7.5 * s))
            body.append(NSBezierPath(ovalIn: NSRect(x: (8.2 - 0.75) * s, y: 4.3 * s + dy, width: 1.5 * s, height: 9 * s)))
            body.append(NSBezierPath(ovalIn: NSRect(x: (11.4 - 0.75) * s, y: 4.3 * s + dy, width: 1.5 * s, height: 9 * s)))
            body.windingRule = .evenOdd
            body.fill()
            // Голова и жало — отдельно, чтобы не стали дырками
            NSBezierPath(ovalIn: NSRect(x: 15.8 * s, y: 7 * s + dy, width: 4.8 * s, height: 4.8 * s)).fill()
            let sting = NSBezierPath()
            sting.move(to: NSPoint(x: 4.7 * s, y: 9.7 * s + dy))
            sting.line(to: NSPoint(x: 2.6 * s, y: 8.8 * s + dy))
            sting.line(to: NSPoint(x: 4.7 * s, y: 7.9 * s + dy))
            sting.close()
            sting.fill()
            // Усики
            let ant = NSBezierPath()
            ant.move(to: NSPoint(x: 19.4 * s, y: 11.6 * s + dy))
            ant.line(to: NSPoint(x: 20.8 * s, y: 13.8 * s + dy))
            ant.move(to: NSPoint(x: 18.0 * s, y: 11.6 * s + dy))
            ant.line(to: NSPoint(x: 18.6 * s, y: 14.0 * s + dy))
            ant.lineWidth = 0.5 * s
            ant.lineCapStyle = .round
            ant.stroke()
            NSBezierPath(ovalIn: NSRect(x: 20.55 * s, y: 13.55 * s + dy, width: 1.0 * s, height: 1.0 * s)).fill()
            NSBezierPath(ovalIn: NSRect(x: 18.35 * s, y: 13.75 * s + dy, width: 1.0 * s, height: 1.0 * s)).fill()
            // Крылья: нижний край у тела, высота дышит с flap
            NSColor.black.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: 6.8 * s, y: 12.6 * s + dy, width: 4.8 * s, height: CGFloat(5.6 * flap) * s)).fill()
            NSBezierPath(ovalIn: NSRect(x: 10.6 * s, y: 12.8 * s + dy, width: 5.4 * s, height: CGFloat(6.2 * flap) * s)).fill()
            NSColor.black.setFill()
        }
    }

    // MARK: Пчёлка в полёте — летит по восьмёрке с пунктирным шлейфом

    private func beeLoopImage(t: TimeInterval, cpu: Double) -> NSImage {
        let speed = 0.18 + cpu * 0.9
        let theta = 2 * Double.pi * speed * t
        let flap = 0.4 + 0.6 * abs(sin(2 * Double.pi * (3 + cpu * 9) * t))
        return Self.render { s in
            func pos(_ th: Double) -> NSPoint {
                NSPoint(x: (11 + 7.2 * sin(th)) * s, y: (11 + 4.6 * sin(2 * th)) * s)
            }
            // Направление полёта по знаку скорости вдоль X
            let dir: CGFloat = pos(theta + 0.01).x >= pos(theta).x ? 1 : -1
            // Пунктирный шлейф
            for k in 1...7 {
                let p = pos(theta - Double(k) * 0.16)
                NSColor.black.withAlphaComponent(0.55 * (1 - Double(k) / 8.5)).setFill()
                NSBezierPath(ovalIn: NSRect(x: p.x - 0.35 * s, y: p.y - 0.35 * s, width: 0.7 * s, height: 0.7 * s)).fill()
            }
            NSColor.black.setFill()
            let p = pos(theta)
            let bx = p.x, by = p.y
            // Тело с полоской-прорезью
            let body = NSBezierPath(ovalIn: NSRect(x: bx - 2.7 * s, y: by - 2.0 * s, width: 5.4 * s, height: 4.0 * s))
            body.append(NSBezierPath(ovalIn: NSRect(x: bx + dir * 0.8 * s - 0.4 * s, y: by - 2.3 * s, width: 0.8 * s, height: 4.6 * s)))
            body.windingRule = .evenOdd
            body.fill()
            // Голова
            NSBezierPath(ovalIn: NSRect(x: bx + dir * 3.3 * s - 1.05 * s, y: by - 1.05 * s, width: 2.1 * s, height: 2.1 * s)).fill()
            // Жало
            let sting = NSBezierPath()
            sting.move(to: NSPoint(x: bx - dir * 2.7 * s, y: by + 0.9 * s))
            sting.line(to: NSPoint(x: bx - dir * 3.6 * s, y: by))
            sting.line(to: NSPoint(x: bx - dir * 2.7 * s, y: by - 0.9 * s))
            sting.close()
            sting.fill()
            // Крыло
            NSColor.black.withAlphaComponent(0.9).setFill()
            NSBezierPath(ovalIn: NSRect(x: bx - 0.4 * dir * s - 1.3 * s, y: by + 1.7 * s, width: 2.6 * s, height: CGFloat(2.2 * flap) * s)).fill()
            NSColor.black.setFill()
        }
    }
}

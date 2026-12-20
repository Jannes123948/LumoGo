import Foundation

/**
 * Sonnenstand ohne Internet (vereinfachte Formeln des Astronomical Almanac, Genauigkeit ≈ 1° —
 * reicht für die Blendwarnung). Lichtbrechung am Horizont wird nicht berücksichtigt.
 */
enum SunPosition {

    /** Azimut (0 = Norden, im Uhrzeigersinn) und Höhe über dem Horizont, beides in Grad. */
    static func at(_ date: Date, _ position: LatLon) -> (azimuth: Double, elevation: Double) {
        let rad = Double.pi / 180
        // Tage seit J2000.0 (1.1.2000, 12:00 UT).
        let n = date.timeIntervalSince1970 / 86_400 + 2_440_587.5 - 2_451_545.0
        let meanLongitude = normalized(280.460 + 0.985_647_4 * n)
        let meanAnomaly = normalized(357.528 + 0.985_600_3 * n) * rad
        let eclipticLongitude = (meanLongitude + 1.915 * sin(meanAnomaly) + 0.020 * sin(2 * meanAnomaly)) * rad
        let obliquity = (23.439 - 0.000_000_4 * n) * rad

        let rightAscension = atan2(cos(obliquity) * sin(eclipticLongitude), cos(eclipticLongitude))
        let declination = asin(sin(obliquity) * sin(eclipticLongitude))
        let siderealTime = normalized(280.460_618_37 + 360.985_647_366_29 * n + position.longitude) * rad
        let hourAngle = siderealTime - rightAscension

        let latitude = position.latitude * rad
        let elevation = asin(sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hourAngle))
        let azimuth = atan2(-sin(hourAngle) * cos(declination),
                            sin(declination) * cos(latitude) - cos(declination) * sin(latitude) * cos(hourAngle))
        return (normalized(azimuth / rad), elevation / rad)
    }

    private static func normalized(_ degrees: Double) -> Double {
        let d = degrees.truncatingRemainder(dividingBy: 360)
        return d < 0 ? d + 360 : d
    }
}

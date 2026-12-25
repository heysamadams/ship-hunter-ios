import Foundation
import CoreLocation

/// The World Magnetic Model 2025, the official source for magnetic variation (NOAA and the British Geological Survey, public
/// domain, https://www.ncei.noaa.gov/products/world-magnetic-model). Good until the end of 2029. After that the numbers keep
/// drifting slowly, so put in the next model's table: a new one comes out every five years.
enum WMM {
    static let epoch = 2025.0
    static let degree = 12

    /// Variation at sea level in degrees, east positive.
    static func variation(_ p: CLLocationCoordinate2D, on date: Date = Date()) -> Double {
        variation(p, year: 1970 + date.timeIntervalSince1970 / 31_556_952)
    }

    static func variation(_ p: CLLocationCoordinate2D, year: Double) -> Double {
        let rad = Double.pi / 180, dt = year - epoch
        let lat = max(-89.99, min(89.99, p.latitude)) * rad, lon = p.longitude * rad
        // From the map's latitude (WGS 84) to the angle and distance from the middle of the Earth, in km.
        let a = 6378.137, f = 1 / 298.257223563, e2 = f * (2 - f)
        let rc = a / sqrt(1 - e2 * sin(lat) * sin(lat))
        let x = rc * cos(lat), z = rc * (1 - e2) * sin(lat)
        let r = hypot(x, z), s = z / r, c = x / r       // sine and cosine of the geocentric latitude
        let turn = lat - asin(s)

        // Schmidt semi-normalised Legendre functions of s, and their slope with latitude.
        let size = degree + 1
        var P = [Double](repeating: 0, count: size * size), D = P
        P[0] = 1
        for n in 1...degree {
            for m in 0...n {
                let i = n * size + m
                if m == n {
                    let k = n == 1 ? 1 : sqrt(1 - 1 / Double(2 * n)), q = i - size - 1
                    P[i] = k * c * P[q]
                    D[i] = k * (c * D[q] - s * P[q])
                } else {
                    let nn = Double(n * n), mm = Double(m * m), down = sqrt(nn - mm), q = i - size
                    let back = m <= n - 2 ? sqrt(Double((n - 1) * (n - 1)) - mm) : 0
                    let P2 = m <= n - 2 ? P[q - size] : 0, D2 = m <= n - 2 ? D[q - size] : 0
                    P[i] = (Double(2 * n - 1) * s * P[q] - back * P2) / down
                    D[i] = (Double(2 * n - 1) * (s * D[q] + c * P[q]) - back * D2) / down
                }
            }
        }

        var north = 0.0, east = 0.0, down = 0.0, at = 0
        for n in 1...degree {
            let reach = pow(6371.2 / r, Double(n + 2))
            for m in 0...n {
                let g = table[at] + dt * table[at + 2], h = table[at + 1] + dt * table[at + 3]
                at += 4
                let cm = cos(Double(m) * lon), sm = sin(Double(m) * lon), i = n * size + m
                let both = g * cm + h * sm
                north -= reach * both * D[i]
                east += reach * Double(m) * (g * sm - h * cm) * P[i] / c
                down -= reach * Double(n + 1) * both * P[i]
            }
        }
        // Back from the Earth's middle to the map's own north.
        return atan2(east, north * cos(turn) + down * sin(turn)) / rad
    }

    /// WMM.COF as published: g, h and how much each changes in a year, for each degree n and order 0 to n (one line a degree).
    private static let table: [Double] = [
        -29351.8,0,12,0,  -1410.8,4545.4,9.7,-21.5,
        -2556.6,0,-11.6,0,  2951.1,-3133.6,-5.2,-27.7,  1649.3,-815.1,-8,-12.1,
        1361,0,-1.3,0,  -2404.1,-56.6,-4.2,4,  1243.8,237.5,0.4,-0.3,  453.6,-549.5,-15.6,-4.1,
        895,0,-1.6,0,  799.5,278.6,-2.4,-1.1,  55.7,-133.9,-6,4.1,  -281.1,212,5.6,1.6,  12.1,-375.6,-7,-4.4,
        -233.2,0,0.6,0,  368.9,45.4,1.4,-0.5,  187.2,220.2,0,2.2,  -138.7,-122.9,0.6,0.4,  -142,43,2.2,1.7,  20.9,106.1,0.9,1.9,
        64.4,0,-0.2,0,  63.8,-18.4,-0.4,0.3,  76.9,16.8,0.9,-1.6,  -115.7,48.8,1.2,-0.4,  -40.9,-59.8,-0.9,0.9,  14.9,10.9,0.3,0.7,  -60.7,72.7,0.9,0.9,
        79.5,0,0,0,  -77,-48.9,-0.1,0.6,  -8.8,-14.4,-0.1,0.5,  59.3,-1,0.5,-0.8,  15.8,23.4,-0.1,0,  2.5,-7.4,-0.8,-1,  -11.1,-25.1,-0.8,0.6,  14.2,-2.3,0.8,-0.2,
        23.2,0,-0.1,0,  10.8,7.1,0.2,-0.2,  -17.5,-12.6,0,0.5,  2,11.4,0.5,-0.4,  -21.7,-9.7,-0.1,0.4,  16.9,12.7,0.3,-0.5,  15,0.7,0.2,-0.6,  -16.8,-5.2,0,0.3,  0.9,3.9,0.2,0.2,
        4.6,0,0,0,  7.8,-24.8,-0.1,-0.3,  3,12.2,0.1,0.3,  -0.2,8.3,0.3,-0.3,  -2.5,-3.3,-0.3,0.3,  -13.1,-5.2,0,0.2,  2.4,7.2,0.3,-0.1,  8.6,-0.6,-0.1,-0.2,  -8.7,0.8,0.1,0.4,  -12.9,10,-0.1,0.1,
        -1.3,0,0.1,0,  -6.4,3.3,0,0,  0.2,0,0.1,0,  2,2.4,0.1,-0.2,  -1,5.3,0,0.1,  -0.6,-9.1,-0.3,-0.1,  -0.9,0.4,0,0.1,  1.5,-4.2,-0.1,0,  0.9,-3.8,-0.1,-0.1,  -2.7,0.9,0,0.2,  -3.9,-9.1,0,0,
        2.9,0,0,0,  -1.5,0,0,0,  -2.5,2.9,0,0.1,  2.4,-0.6,0,0,  -0.6,0.2,0,0.1,  -0.1,0.5,-0.1,0,  -0.6,-0.3,0,0,  -0.1,-1.2,0,0.1,  1.1,-1.7,-0.1,0,  -1,-2.9,-0.1,0,  -0.2,-1.8,-0.1,0,  2.6,-2.3,-0.1,0,
        -2,0,0,0,  -0.2,-1.3,0,0,  0.3,0.7,0,0,  1.2,1,0,-0.1,  -1.3,-1.4,0,0.1,  0.6,0,0,0,  0.6,0.6,0.1,0,  0.5,-0.1,0,0,  -0.1,0.8,0,0,  -0.4,0.1,0,0,  -0.2,-1,-0.1,0,  -1.3,0.1,0,0,  -0.7,0.2,-0.1,-0.1,
    ]
}

package com.waka.geo;

import java.math.BigDecimal;
import java.math.RoundingMode;
import java.util.List;
import java.util.regex.Pattern;

/** Google's encoded polyline format, five decimals: encoding of points, and the shape check of a received path. */
public final class Polylines {
    /** Printable ASCII from '?' (63) to '~' (126): the alphabet of an encoded polyline. */
    private static final Pattern VALID = Pattern.compile("[\\x3F-\\x7E]{2,20000}");

    private Polylines() { }

    public static String encode(List<GeoPoint> points) {
        if (points == null || points.size() < 2) throw new IllegalArgumentException("PATH_POINTS");
        StringBuilder out = new StringBuilder();
        long lastLat = 0, lastLon = 0;
        for (GeoPoint p : points) {
            long lat = e5(p.latitude()), lon = e5(p.longitude());
            value(out, lat - lastLat);
            value(out, lon - lastLon);
            lastLat = lat;
            lastLon = lon;
        }
        return out.toString();
    }

    public static boolean valid(String encoded) { return encoded != null && VALID.matcher(encoded).matches(); }

    /**
     * How far a point is from a drawn path, in metres (straight lines between its points, flat Earth: right to about 1 %
     * in Cameroon); {@link Double#MAX_VALUE} for a path that cannot be read.
     */
    public static double metresTo(String encoded, GeoPoint point) {
        if (!valid(encoded) || point == null) return Double.MAX_VALUE;
        double px = point.longitude().doubleValue(), py = point.latitude().doubleValue();
        double perLat = 111_000, perLon = 111_000 * Math.cos(Math.toRadians(py));
        double best = Double.MAX_VALUE, ax = 0, ay = 0;
        long lat = 0, lon = 0;
        int i = 0, points = 0;
        while (i < encoded.length()) {
            long[] delta = new long[2];
            for (int axis = 0; axis < 2; axis++) {
                long v = 0;
                int shift = 0, b;
                do {
                    if (i >= encoded.length() || shift > 35) return Double.MAX_VALUE;
                    b = encoded.charAt(i++) - 63;
                    v |= (long) (b & 0x1f) << shift;
                    shift += 5;
                } while (b >= 0x20);
                delta[axis] = (v & 1) != 0 ? ~(v >> 1) : v >> 1;
            }
            lat += delta[0];
            lon += delta[1];
            double bx = (lon / 1e5 - px) * perLon, by = (lat / 1e5 - py) * perLat;
            if (points++ == 0) best = Math.hypot(bx, by);
            else {
                double dx = bx - ax, dy = by - ay, length = dx * dx + dy * dy;
                double t = length == 0 ? 0 : Math.max(0, Math.min(1, -(ax * dx + ay * dy) / length));
                best = Math.min(best, Math.hypot(ax + t * dx, ay + t * dy));
            }
            ax = bx;
            ay = by;
        }
        return best;
    }

    private static long e5(BigDecimal degrees) { return degrees.movePointRight(5).setScale(0, RoundingMode.HALF_UP).longValueExact(); }

    private static void value(StringBuilder out, long delta) {
        long v = delta < 0 ? ~(delta << 1) : delta << 1;
        while (v >= 0x20) {
            out.append((char) ((0x20 | (v & 0x1f)) + 63));
            v >>= 5;
        }
        out.append((char) (v + 63));
    }
}

package com.waka.geo;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * Founder, 11 December 2026: « rends le disponible dans toutes les villes du Cameroun, mais restreint au pays quand
 * même ». A point is served when it is inside the border of Cameroon (Natural Earth 1:10m, public domain), or at most
 * {@link #TOLERANCE_METRES} from that line: the drawn border is 1 to 2 km precise, so a town on the border (Kousseri,
 * Kyé-Ossi) is never refused, while N'Djamena's centre, about 1.5 km beyond the Chari, stays outside.
 */
public final class CountryServiceArea implements ServiceArea {
    public static final int TOLERANCE_METRES = 1_200;
    private static final String RESOURCE = "/geo/cameroun-frontiere.txt";
    /** Cameroon, read once from the resource of the jar. */
    public static final CountryServiceArea CAMEROON = load(RESOURCE);

    /** Vertices in degrees, in the order of the outline (the last one joins the first). */
    private final double[] lat, lng;
    private final double minLat, maxLat, minLng, maxLng;

    CountryServiceArea(double[] lat, double[] lng) {
        if (lat.length != lng.length || lat.length < 3) throw new IllegalArgumentException("INVALID_BORDER");
        this.lat = lat.clone();
        this.lng = lng.clone();
        double a = 90, b = -90, c = 180, d = -180;
        for (int i = 0; i < lat.length; i++) {
            if (!Double.isFinite(lat[i]) || !Double.isFinite(lng[i]) || Math.abs(lat[i]) > 90 || Math.abs(lng[i]) > 180) {
                throw new IllegalArgumentException("INVALID_BORDER");
            }
            a = Math.min(a, lat[i]); b = Math.max(b, lat[i]); c = Math.min(c, lng[i]); d = Math.max(d, lng[i]);
        }
        // The box grows by the tolerance (0.02 degree is more than 2 km at these latitudes).
        minLat = a - 0.02; maxLat = b + 0.02; minLng = c - 0.02; maxLng = d + 0.02;
    }

    static CountryServiceArea load(String resource) {
        try (InputStream in = CountryServiceArea.class.getResourceAsStream(resource)) {
            if (in == null) throw new IllegalStateException("BORDER_MISSING");
            List<double[]> points = new ArrayList<>();
            BufferedReader reader = new BufferedReader(new InputStreamReader(in, StandardCharsets.US_ASCII));
            for (String line; (line = reader.readLine()) != null; ) {
                line = line.strip();
                if (line.isEmpty() || line.startsWith("#")) continue;
                String[] parts = line.split(" ");
                if (parts.length != 2) throw new IllegalStateException("BORDER_LINE");
                points.add(new double[] { Double.parseDouble(parts[0]), Double.parseDouble(parts[1]) });
            }
            double[] la = new double[points.size()], ln = new double[points.size()];
            for (int i = 0; i < la.length; i++) { la[i] = points.get(i)[0]; ln[i] = points.get(i)[1]; }
            return new CountryServiceArea(la, ln);
        } catch (IOException e) {
            throw new UncheckedIOException(e);
        }
    }

    @Override
    public boolean covers(GeoPoint point) {
        if (point == null) return false;
        double y = point.latitude().doubleValue(), x = point.longitude().doubleValue();
        if (!Double.isFinite(y) || !Double.isFinite(x) || y < minLat || y > maxLat || x < minLng || x > maxLng) return false;
        return inside(y, x) || borderMetres(y, x) <= TOLERANCE_METRES;
    }

    /** Ray casting: inside when a ray towards the east crosses the outline an odd number of times. */
    boolean inside(double y, double x) {
        boolean in = false;
        for (int i = 0, j = lat.length - 1; i < lat.length; j = i++) {
            if ((lat[i] > y) != (lat[j] > y) && x < (lng[j] - lng[i]) * (y - lat[i]) / (lat[j] - lat[i]) + lng[i]) in = !in;
        }
        return in;
    }

    /** Distance in metres to the nearest side of the outline, on a plane scaled at the point's latitude. */
    double borderMetres(double y, double x) {
        double k = Math.cos(Math.toRadians(y)), best = Double.MAX_VALUE;
        for (int i = 0, j = lat.length - 1; i < lat.length; j = i++) {
            double ax = lng[j] * k, ay = lat[j], bx = lng[i] * k, by = lat[i], px = x * k;
            double dx = bx - ax, dy = by - ay, len = dx * dx + dy * dy;
            double t = len == 0 ? 0 : Math.max(0, Math.min(1, ((px - ax) * dx + (y - ay) * dy) / len));
            double ex = (px - ax - t * dx) * 111_320, ey = (y - ay - t * dy) * 110_574;
            best = Math.min(best, Math.sqrt(ex * ex + ey * ey));
        }
        return best;
    }
}

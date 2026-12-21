package com.waka.pricing.infrastructure;

import com.waka.pricing.domain.FareBand;
import com.waka.pricing.domain.FareSchedule;
import com.waka.pricing.domain.PricingException;
import java.util.ArrayList;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/** Lecture seule, version explicite ; aucune recherche de grille « active » implicite. */
@Repository
// Spring traduit les exceptions @Repository au moyen d'un proxy de sous-classe.
// La classe reste donc extensible ; l'instantane FareSchedule reste immuable.
public class JdbcFareScheduleRepository {
    private final JdbcTemplate jdbc;
    /** Les grilles deja lues : une version publiee ne change jamais, un nouveau prix porte un nouveau nom (R04). */
    private final java.util.concurrent.ConcurrentHashMap<String, FareSchedule> known = new java.util.concurrent.ConcurrentHashMap<>();

    public JdbcFareScheduleRepository(JdbcTemplate jdbc) { this.jdbc = jdbc; }

    public FareSchedule findByVersion(String version) {
        if (version == null || !version.matches("[A-Za-z0-9][A-Za-z0-9._-]{0,63}")) {
            throw new PricingException(PricingException.Code.UNKNOWN_FARE_VERSION);
        }
        FareSchedule kept = known.get(version);
        if (kept != null) return kept;
        FareSchedule read = read(version);
        known.put(version, read);
        return read;
    }

    private FareSchedule read(String version) {
        // Une requete liee et un seul resultat coherent, sans concatenation SQL.
        return jdbc.query("""
                SELECT s.version, s.currency, s.vip_referral_units, s.seat_payer_referral_xaf,
                       s.seat_driver_referral_xaf, b.band_code, b.lower_metres,
                       b.upper_metres, b.upper_inclusive, b.unit_price_xaf, b.vip_price_xaf, b.base_unit_price_xaf, b.base_vip_price_xaf
                FROM fare_schedule s
                LEFT JOIN fare_band b ON b.schedule_version = s.version
                WHERE s.version = ?
                ORDER BY b.lower_metres
                """, rs -> {
            var bands = new ArrayList<FareBand>();
            String foundVersion = null;
            String currency = null;
            int vipReferralUnits = FareSchedule.ORIGINAL_VIP_REFERRAL_UNITS;
            int seatPayer = FareSchedule.ORIGINAL_PAYER_REFERRAL_XAF, seatDriver = FareSchedule.ORIGINAL_DRIVER_REFERRAL_XAF;
            while (rs.next()) {
                foundVersion = rs.getString("version");
                currency = rs.getString("currency");
                vipReferralUnits = rs.getInt("vip_referral_units");
                seatPayer = rs.getInt("seat_payer_referral_xaf");
                seatDriver = rs.getInt("seat_driver_referral_xaf");
                if (rs.getString("band_code") != null) {
                    bands.add(new FareBand(rs.getString("band_code"), rs.getInt("lower_metres"),
                            rs.getInt("upper_metres"), rs.getBoolean("upper_inclusive"),
                            rs.getInt("unit_price_xaf"), rs.getObject("vip_price_xaf", Integer.class),
                            rs.getObject("base_unit_price_xaf", Integer.class), rs.getObject("base_vip_price_xaf", Integer.class)));
                }
            }
            if (foundVersion == null) {
                throw new PricingException(PricingException.Code.UNKNOWN_FARE_VERSION);
            }
            return new FareSchedule(foundVersion, currency, bands, vipReferralUnits, seatPayer, seatDriver);
        }, version);
    }
}

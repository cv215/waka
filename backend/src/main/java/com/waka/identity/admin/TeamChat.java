package com.waka.identity.admin;

import com.waka.finance.MoneySeals;
import com.waka.identity.admin.PersistentAdminService.AdminContext;
import com.waka.identity.files.FileException;
import com.waka.identity.files.PhotoSanitizer;
import com.waka.identity.files.TeamChatFiles;
import com.waka.identity.profile.ProfileCrypto;
import com.waka.identity.session.PersistentSessionService.AuthenticatedSession;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Clock;
import java.time.Duration;
import java.time.Instant;
import java.time.LocalDateTime;
import java.time.ZoneOffset;
import java.time.ZonedDateTime;
import java.time.temporal.ChronoUnit;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collection;
import java.util.Comparator;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Objects;
import java.util.UUID;
import java.util.concurrent.ConcurrentHashMap;
import java.util.function.BiFunction;
import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import org.springframework.jdbc.core.JdbcTemplate;

/**
 * K114. Founder, 31 December 2026: « fais un chat dans la partie de ouimoon me permettant d'ecrire au groupe ou d'envoyer des
 * images et d'ecrire aussi à chacun individuellement ». His answers the same day: the team of the administration; everybody
 * writes and sends pictures in the group; in private, himself and the deputy with each person, and each chief has the group
 * of his service.
 *
 * <p>A conversation is never stored: it is worked out at each call from the sealed functions and posts, and its identifier is
 * a keyed print of who it is for. An identifier that is not in the caller's own list does not exist for him (404), so nobody
 * reads or writes elsewhere by changing it, and a right taken away closes the conversation at once. Texts and pictures are
 * encrypted and kept {@link #KEPT}; a message taken back is erased. No line here ever says a name or a text to the phones.
 */
public final class TeamChat {
    public static final int MAX_TEXT = 2000, MAX_LINES = 60, LISTED = 50, PER_MINUTE = 20, TEXTS_A_DAY = 1000, PICTURES_A_DAY = 60;
    public static final Duration KEPT = Duration.ofDays(365);
    /** A phone is told of a message only once it is this old: a page open on the conversation asks every 5 seconds and says at once that it was read. */
    static final Duration SETTLED = Duration.ofSeconds(8);
    static final Duration SPACING = Duration.ofMinutes(1);
    /** The rest of the team is read again after this; the caller himself, at each call. */
    private static final Duration TEAM_FRESH = Duration.ofSeconds(15), NAME_FRESH = Duration.ofMinutes(5);
    /** Counted for the bubble up to this, by conversation: past it, the number says nothing more. */
    private static final int MOST_UNREAD = 100;
    private static final String TEXT_AAD = "waka-team-message-v1", FORMER = "Ancien membre";

    /** The first name somebody gave to his Ouimoon account, or null. */
    public interface Names { String of(UUID account); }

    public record PersonView(String name, String post, boolean you) {
        @Override public String toString() { return "TeamChatPerson[REDACTED]"; }
    }
    /** {@code kind}: text, photo or removed; the beginning of the text only. */
    public record LastView(String kind, String text, String by, boolean mine, Instant at) {
        @Override public String toString() { return "TeamChatLast[REDACTED]"; }
    }
    /** {@code kind}: team, service or direct; {@code post}: of the other person, in a private conversation that shows his name. */
    public record ConversationView(UUID id, String kind, String title, String post, List<PersonView> people, int unread, LastView last) {
        @Override public String toString() { return "TeamConversation[REDACTED]"; }
    }
    /** {@code removesAny}: this person may take back everybody's messages. */
    public record Home(List<ConversationView> conversations, boolean removesAny) { }
    /** {@code by}: the first name, or the post; {@code post}: with a first name only. {@code removedBy}: author or founder. */
    public record MessageView(UUID id, long seq, String by, String post, boolean mine, String kind, String text, Integer width, Integer height, Instant at,
            String removedBy, boolean removable, boolean idempotentReplay) {
        @Override public String toString() { return "TeamMessage[REDACTED]"; }
    }
    /** Oldest first. {@code stamp}: given back, it says whether anything changed since. {@code more}: older ones exist. */
    public record MessagesView(String stamp, List<MessageView> messages, boolean more) { }
    public record Unread(int count) { }
    public record Picture(byte[] jpeg) {
        @Override public String toString() { return "TeamPicture[REDACTED]"; }
    }

    private record Person(String account, boolean founder, StaffPost post, StaffPost.Level level, Instant since) {
        /** « moi et le supléant »: they write to each person, and are in the group of each service. */
        boolean principal() { return founder || post == StaffPost.SUPPLEANT; }
        boolean chief() { return level == StaffPost.Level.CHEF; }
        String label() {
            if (founder) return "Fondateur";
            if (post == null) return "Agent";
            return post == StaffPost.SUPPLEANT ? "Suppléant" : post.label() + (chief() ? " (responsable)" : "");
        }
        boolean sameRightsAs(Person other) { return founder == other.founder && post == other.post && level == other.level; }
    }
    private record Team(Instant at, Map<String, Person> people) { }
    private record Conversation(String id, String kind, StaffPost post, List<Person> people) { }
    private record Shown(String by, String post) { }
    private record Named(String name, Instant at) { }
    private record Out<T>(T value, AdminException.Code refusal) { }

    private final PersistentAdminService admin;
    private final StaffNotices notices;
    private final TeamChatFiles files;
    private final ProfileCrypto vault;
    private final byte[] macKey;
    private final Clock clock;
    private final JdbcTemplate jdbc;
    private final String gate;
    private final Map<String, Named> known = new ConcurrentHashMap<>();
    private volatile Names names;
    private volatile Team team;

    public TeamChat(PersistentAdminService admin, StaffNotices notices, TeamChatFiles files, ProfileCrypto vault, byte[] macKey, Clock clock) {
        this.admin = Objects.requireNonNull(admin);
        this.notices = Objects.requireNonNull(notices);
        this.files = Objects.requireNonNull(files);
        this.vault = Objects.requireNonNull(vault);
        if (macKey == null || macKey.length < 32) throw new IllegalArgumentException("TEAM_CHAT_KEY");
        this.macKey = macKey.clone();
        this.clock = Objects.requireNonNull(clock);
        this.jdbc = admin.jdbc();
        this.gate = admin.gate();
    }
    public void useNames(Names names) { this.names = Objects.requireNonNull(names); }

    // ---- Reading ----

    /** Every conversation of this person, even those nobody wrote in yet. */
    public Home home(char[] token, String client, char[] adminToken) {
        return with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            Seen seen = seen(context, now);
            Person me = seen.me;
            var mine = seen.mine;
            Map<String, Integer> unread = unread(me, mine, now, 0);
            Map<String, Shown> shown = shown(seen.team, now);
            Map<String, LastView> last = last(me, mine, shown);
            var views = new ArrayList<ConversationView>();
            for (Conversation one : mine) {
                String title, post = null;
                if (one.kind.equals("direct")) {
                    Shown other = shown.get(one.people.stream().filter(person -> !person.account.equals(me.account)).findFirst().orElseThrow().account);
                    title = other.by;
                    post = other.post;
                } else title = one.post == null ? "Toute l’équipe" : service(one.post);
                views.add(new ConversationView(UUID.fromString(one.id), one.kind, title, post, one.people.stream().map(person -> {
                    Shown as = shown.get(person.account);
                    return new PersonView(as.post == null ? null : as.by, as.post == null ? as.by : as.post, person.account.equals(me.account));
                }).toList(), unread.getOrDefault(one.id, 0), last.get(one.id)));
            }
            return new Out<>(new Home(List.copyOf(views), me.founder), null);
        });
    }

    /** The number on the bubble, read often. */
    public Unread unread(char[] token, String client, char[] adminToken) {
        return with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            Seen seen = seen(context, now);
            return new Out<>(new Unread(unread(seen.me, seen.mine, now, 0).values().stream().mapToInt(Integer::intValue).sum()), null);
        });
    }

    /**
     * The latest {@link #LISTED} messages, or those before {@code before}. Null when {@code knownStamp} still says everything:
     * an open conversation asks every few seconds, and the answer is then empty.
     */
    public MessagesView messages(char[] token, String client, char[] adminToken, UUID conversation, Long before, String knownStamp) {
        if (conversation == null || before != null && before < 1) throw invalid();
        return with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            Seen seen = seen(context, now);
            Conversation one = seen.conversation(conversation);
            if (one == null) return new Out<MessagesView>(null, AdminException.Code.NOT_FOUND);
            // The last message and the last one taken back: both are the end of an index, however long the conversation is.
            String stamp = jdbc.queryForObject("SELECT COALESCE(MAX(seq),0) FROM team_message WHERE gate_hash=? AND conversation_id=?", Long.class, gate, one.id) + "-"
                    + jdbc.queryForObject("SELECT COALESCE(DATE_FORMAT(MAX(removed_at),'%y%m%d%H%i%s%f'),'0') FROM team_message WHERE gate_hash=? AND conversation_id=?",
                            String.class, gate, one.id);
            if (before == null && stamp.equals(knownStamp)) return new Out<MessagesView>(null, null);
            var rows = jdbc.query("SELECT " + COLUMNS + " FROM team_message WHERE gate_hash=? AND conversation_id=? AND seq<? ORDER BY seq DESC LIMIT " + (LISTED + 1),
                    (rs, n) -> row(rs), gate, one.id, before == null ? Long.MAX_VALUE : before);
            boolean more = rows.size() > LISTED;
            Map<String, Shown> shown = shown(seen.team, now);
            var views = new ArrayList<MessageView>();
            for (Row row : more ? rows.subList(0, LISTED) : rows) views.addFirst(view(row, seen.me, shown, false));
            return new Out<>(new MessagesView(stamp, List.copyOf(views), more), null);
        });
    }

    /** This person has seen the conversation up to that message. Never goes back. */
    public void read(char[] token, String client, char[] adminToken, UUID conversation, long upTo) {
        if (conversation == null || upTo < 1) throw invalid();
        with(token, client, adminToken, (session, context) -> {
            Seen seen = seen(context, micros(session.serverTime()));
            Conversation one = seen.conversation(conversation);
            if (one == null) return new Out<Boolean>(null, AdminException.Code.NOT_FOUND);
            jdbc.update("INSERT INTO team_message_reader (gate_hash,conversation_id,account_id,read_seq) SELECT ?,?,?,COALESCE(MAX(seq),0) FROM team_message "
                    + "WHERE gate_hash=? AND conversation_id=? AND seq<=? ON DUPLICATE KEY UPDATE read_seq=GREATEST(read_seq,VALUES(read_seq))",
                    gate, one.id, seen.me.account, gate, one.id, upTo);
            return new Out<>(Boolean.TRUE, null);
        });
    }

    /** The picture of a message, for the people of that conversation only. */
    public Picture picture(char[] token, String client, char[] adminToken, UUID conversation, UUID message) {
        if (conversation == null || message == null) throw invalid();
        String file = with(token, client, adminToken, (session, context) -> {
            Conversation one = seen(context, micros(session.serverTime())).conversation(conversation);
            if (one == null) return new Out<String>(null, AdminException.Code.NOT_FOUND);
            var found = jdbc.queryForList("SELECT photo_file_id FROM team_message WHERE gate_hash=? AND id=? AND conversation_id=? AND kind='photo' AND removed_at IS NULL",
                    String.class, gate, message.toString(), one.id);
            return found.isEmpty() ? new Out<String>(null, AdminException.Code.NOT_FOUND) : new Out<>(found.getFirst(), null);
        });
        try { return new Picture(files.read(UUID.fromString(file))); }
        catch (FileException unreadable) { throw new AdminException(AdminException.Code.SERVICE_UNAVAILABLE); }
    }

    // ---- Writing ----

    /** The same key with the same text gives the first message again; with another text, 409. */
    public MessageView send(char[] token, String client, char[] adminToken, UUID conversation, UUID key, String text) {
        if (conversation == null || key == null || text == null) throw invalid();
        String clean = text.strip();
        if (clean.isEmpty() || clean.length() > MAX_TEXT || clean.chars().filter(c -> c == '\n').count() >= MAX_LINES
                || clean.codePoints().anyMatch(c -> Character.isISOControl(c) && c != '\n' || reorders(c) || c >= 0xD800 && c <= 0xDFFF)) throw invalid();
        return with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            Seen seen = seen(context, now);
            Person me = seen.me;
            Conversation one = seen.conversation(conversation);
            if (one == null) return new Out<MessageView>(null, AdminException.Code.NOT_FOUND);
            String request = mac("request", me.account, key.toString()), payload = mac("text", one.id, clean);
            var before = before(seen, request, payload, now, "text");
            if (before != null) return before;
            String id = UUID.randomUUID().toString();
            byte[] cipher = vault.encrypt(clean.getBytes(StandardCharsets.UTF_8), ProfileCrypto.aad(TEXT_AAD, gate, one.id, id, vault.keyId()));
            jdbc.update("INSERT INTO team_message (gate_hash,id,conversation_id,author_account_id,kind,key_id,text_cipher,request_mac,payload_mac,created_at,erase_after) "
                    + "VALUES (?,?,?,?,'text',?,?,?,?,?,?)", gate, id, one.id, me.account, vault.keyId(), cipher, request, payload, sql(now), sql(now.plus(KEPT)));
            return new Out<>(message(id, seen, now, false), null);
        });
    }

    /**
     * A picture. Who sends it, where, how often and whether it already arrived are looked at before the picture is opened; it
     * is made again as a plain JPEG, without the place where it was taken.
     */
    public MessageView sendPicture(char[] token, String client, char[] adminToken, UUID conversation, UUID key, String declaredType, byte[] received) {
        if (conversation == null || key == null || received == null || received.length == 0) throw invalid();
        String print = mac("picture", HexFormat.of().formatHex(sha256(received)));
        MessageView already = with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            Seen seen = seen(context, now);
            Conversation one = seen.conversation(conversation);
            if (one == null) return new Out<MessageView>(null, AdminException.Code.NOT_FOUND);
            var before = before(seen, mac("request", seen.me.account, key.toString()), mac("photo", one.id, print), now, "photo");
            return before == null ? new Out<MessageView>(null, null) : before;
        });
        if (already != null) return already;
        PhotoSanitizer.Sanitized picture;
        UUID file = UUID.randomUUID();
        try {
            picture = TeamChatFiles.clean(received, declaredType);
            files.write(file, picture.jpeg());
        } catch (FileException refused) {
            throw new AdminException(refused.code() == FileException.Code.INVALID_FILE ? AdminException.Code.INVALID_REQUEST : AdminException.Code.SERVICE_UNAVAILABLE);
        }
        boolean kept = false;
        try {
            MessageView sent = with(token, client, adminToken, (session, context) -> {
                Instant now = micros(session.serverTime());
                Seen seen = seen(context, now);
                Person me = seen.me;
                Conversation one = seen.conversation(conversation);
                if (one == null) return new Out<MessageView>(null, AdminException.Code.NOT_FOUND);
                String request = mac("request", me.account, key.toString()), payload = mac("photo", one.id, print);
                var before = before(seen, request, payload, now, "photo");
                if (before != null) return before;
                String id = UUID.randomUUID().toString();
                jdbc.update("INSERT INTO team_message (gate_hash,id,conversation_id,author_account_id,kind,key_id,photo_file_id,photo_width,photo_height,request_mac,payload_mac,"
                        + "created_at,erase_after) VALUES (?,?,?,?,'photo',?,?,?,?,?,?,?,?)", gate, id, one.id, me.account, vault.keyId(), file.toString(), picture.width(),
                        picture.height(), request, payload, sql(now), sql(now.plus(KEPT)));
                return new Out<>(message(id, seen, now, false), null);
            });
            kept = !sent.idempotentReplay();
            return sent;
        } finally {
            Arrays.fill(picture.jpeg(), (byte) 0);
            if (!kept) files.deleteQuietly(file);
        }
    }

    /** One's own message, or anybody's for the founder: the text and the picture are erased, and the line says it. */
    public MessageView remove(char[] token, String client, char[] adminToken, UUID conversation, UUID message) {
        if (conversation == null || message == null) throw invalid();
        var picture = new String[1];
        MessageView removed = with(token, client, adminToken, (session, context) -> {
            Instant now = micros(session.serverTime());
            Seen seen = seen(context, now);
            Person me = seen.me;
            Conversation one = seen.conversation(conversation);
            var found = one == null ? List.<Object[]>of() : jdbc.query("SELECT author_account_id,removed_at,photo_file_id FROM team_message WHERE gate_hash=? AND id=? AND conversation_id=? FOR UPDATE",
                    (rs, n) -> new Object[] { rs.getString(1), rs.getObject(2), rs.getString(3) }, gate, message.toString(), one.id);
            if (found.isEmpty()) return new Out<MessageView>(null, AdminException.Code.NOT_FOUND);
            boolean own = me.account.equals(found.getFirst()[0]);
            if (!own && !me.founder) return new Out<MessageView>(null, AdminException.Code.NOT_AUTHORIZED);
            if (found.getFirst()[1] != null) return new Out<>(message(message.toString(), seen, now, true), null);
            jdbc.update("UPDATE team_message SET removed_at=?,removed_by=?,text_cipher=NULL,photo_file_id=NULL WHERE gate_hash=? AND id=?", sql(now), own ? "author" : "founder",
                    gate, message.toString());
            if (!own) admin.auditEvent(now, "TEAM_MESSAGE_REMOVED", me.account, "ADMIN_SESSION", "team_message", message.toString(), "FOUNDER_CHOICE", context.adminSessionId().toString());
            picture[0] = (String) found.getFirst()[2];
            return new Out<>(message(message.toString(), seen, now, false), null);
        });
        if (picture[0] != null) files.deleteQuietly(UUID.fromString(picture[0]));
        return removed;
    }

    // ---- The phones, and the hour ----

    /**
     * Every few seconds: the people who have messages they have not read, and were not told of yet. From 7:00 to 21:00 in
     * Douala; what came at night makes one notification in the morning. Returns how many people were reached.
     */
    public int tellPhones() {
        Instant now = micros(clock.instant());
        ZonedDateTime local = now.atZone(StaffNotices.DOUALA);
        if (!notices.notifiesPhones() || !StaffNotices.daytime(local)) return 0;
        Long newest = jdbc.queryForObject("SELECT MAX(seq) FROM team_message WHERE gate_hash=? AND created_at<=?", Long.class, gate, sql(now.minus(SETTLED)));
        if (newest == null) return 0;
        record Waiting(String account, long told, Instant at) { }
        var people = jdbc.query("SELECT d.account_id,COALESCE(t.told_seq,0),t.told_at FROM (SELECT DISTINCT account_id FROM staff_push_device WHERE gate_hash=?) d "
                + "LEFT JOIN team_message_told t ON t.gate_hash=? AND t.account_id=d.account_id WHERE COALESCE(t.told_seq,0)<?",
                (rs, n) -> new Waiting(rs.getString(1), rs.getLong(2), rs.getObject(3) == null ? null : instant(rs.getObject(3, LocalDateTime.class))), gate, gate, newest);
        if (people.isEmpty()) return 0;
        Team everybody = readTeam(now);
        int reached = 0;
        for (Waiting one : people) {
            Person person = everybody.people.get(one.account);
            if (person == null) continue;
            var mine = conversationsOf(everybody, person);
            boolean fresh = !unread(person, mine, now.minus(SETTLED), one.told).isEmpty();
            if (fresh && one.at != null && one.at.plus(SPACING).isAfter(now)) continue;
            int count = fresh ? unread(person, mine, now.minus(SETTLED), 0).values().stream().mapToInt(Integer::intValue).sum() : 0;
            // Written first: a second server, or one that stops here, never tells it twice.
            if (!first(one.account, one.told, newest, fresh ? now : one.at) || !fresh) continue;
            StaffNotices.Reach reach = notices.messages(one.account, count, local);
            if (reach == StaffNotices.Reach.ARRIVED) reached++;
            // The push service is down: told again in a minute.
            if (reach == StaffNotices.Reach.OUTAGE) jdbc.update("UPDATE team_message_told SET told_seq=? WHERE gate_hash=? AND account_id=? AND told_seq=?", one.told, gate, one.account, newest);
        }
        return reached;
    }

    /** False when another server moved this mark in the meantime: it tells the phones itself. */
    private boolean first(String account, long told, long newest, Instant at) {
        LocalDateTime when = at == null ? null : sql(at);
        return jdbc.update("UPDATE team_message_told SET told_seq=?,told_at=? WHERE gate_hash=? AND account_id=? AND told_seq=?", newest, when, gate, account, told) == 1
                || told == 0 && jdbc.update("INSERT IGNORE INTO team_message_told (gate_hash,account_id,told_seq,told_at) VALUES (?,?,?,?)", gate, account, newest, when) == 1;
    }

    /** Once an hour: what is older than a year goes, with its picture; and the pictures no message shows. */
    public int sweep(Instant at, int limit) {
        var old = jdbc.query("SELECT id,photo_file_id FROM team_message WHERE gate_hash=? AND erase_after<=? ORDER BY erase_after LIMIT " + Math.max(1, limit),
                (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, sql(micros(at)));
        for (String[] row : old) {
            jdbc.update("DELETE FROM team_message WHERE gate_hash=? AND id=?", gate, row[0]);
            if (row[1] != null) files.deleteQuietly(UUID.fromString(row[1]));
        }
        files.sweep(clock.instant(), file -> !jdbc.queryForList("SELECT id FROM team_message WHERE gate_hash=? AND photo_file_id=?", String.class, gate, file.toString()).isEmpty());
        return old.size();
    }

    // ---- Who, and where ----

    /** One look at the team, kept for the whole call: what another call reads in the meantime changes nothing here. */
    private record Seen(Person me, Team team, List<Conversation> mine) {
        Conversation conversation(UUID id) { return mine.stream().filter(one -> one.id.equals(id.toString())).findFirst().orElse(null); }
    }
    /** The person signed in, whose functions were just checked and whose post is read now. */
    private Seen seen(AdminContext context, Instant now) {
        String account = context.accountId().toString();
        Person fresh = readPeople(List.of(account), Map.of(account, context.functions().contains(AdminFunction.HABILITATIONS))).get(account);
        Team current = team;
        Person before = current == null ? null : current.people.get(account);
        if (before == null || current.at.plus(TEAM_FRESH).isBefore(now) || current.at.isAfter(now) || !fresh.sameRightsAs(before)) {
            current = readTeam(now);
            team = current;
        }
        Person me = current.people.getOrDefault(account, fresh);
        return new Seen(me, current, conversationsOf(current, me));
    }

    /** Everybody who really holds a function today, and whose account is open. */
    private Team readTeam(Instant now) {
        var founders = new LinkedHashMap<String, Boolean>();
        for (String account : jdbc.queryForList("SELECT DISTINCT g.account_id FROM admin_grant g JOIN identity_account a ON a.gate_hash=g.gate_hash AND a.id=g.account_id "
                + "WHERE g.gate_hash=? AND g.revoked_at IS NULL AND a.status='ACTIVE' ORDER BY g.account_id", String.class, gate)) {
            var functions = admin.functionsOf(account);
            if (!functions.isEmpty()) founders.put(account, functions.contains(AdminFunction.HABILITATIONS));
        }
        return new Team(now, readPeople(founders.keySet(), founders));
    }

    private Map<String, Person> readPeople(Collection<String> accounts, Map<String, Boolean> founders) {
        var posts = new HashMap<String, Object[]>();
        jdbc.query("SELECT account_id,post,post_level,assigned_at FROM admin_staff_post WHERE gate_hash=?", rs -> {
            if (accounts.contains(rs.getString(1))) posts.put(rs.getString(1), new Object[] { StaffPost.parse(rs.getString(2)), StaffPost.parseLevel(rs.getString(3)),
                    instant(rs.getObject(4, LocalDateTime.class)) });
        }, gate);
        var sealed = posts.isEmpty() ? java.util.Set.<String>of() : MoneySeals.genuine(jdbc, gate, MoneySeals.Kind.POST, posts.keySet());
        var people = new LinkedHashMap<String, Person>();
        for (String account : accounts) {
            Object[] post = sealed.contains(account) ? posts.get(account) : null;
            boolean founder = founders.get(account);
            people.put(account, new Person(account, founder, post == null ? null : (StaffPost) post[0], post == null ? null : (StaffPost.Level) post[1],
                    founder || post == null ? Instant.EPOCH : (Instant) post[2]));
        }
        return people;
    }

    /**
     * The only place that decides who is in which conversation. The team, then the services, then each person. K119: a prospector
     * works in the street, not in the office: he writes to the founder and to the deputy, and is not in the group of the team.
     */
    private List<Conversation> conversationsOf(Team team, Person me) {
        var everybody = List.copyOf(team.people.values());
        var mine = new ArrayList<Conversation>();
        var office = everybody.stream().filter(person -> person.founder || person.post != StaffPost.PROSPECTEUR).toList();
        if (office.size() > 1 && office.contains(me)) mine.add(new Conversation(id("team"), "team", null, office));
        for (StaffPost post : StaffPost.values()) {
            if (post == StaffPost.SUPPLEANT || !me.principal() && me.post != post) continue;
            var service = everybody.stream().filter(person -> person.post == post).toList();
            if (service.size() < 2 || service.stream().noneMatch(Person::chief)) continue;
            mine.add(new Conversation(id("service", post.name()), "service", post, everybody.stream().filter(person -> person.post == post || person.principal()).toList()));
        }
        for (Person other : everybody) {
            if (other.account.equals(me.account) || !me.principal() && !other.principal()) continue;
            boolean first = me.account.compareTo(other.account) < 0;
            mine.add(new Conversation(id("direct", first ? me.account : other.account, first ? other.account : me.account), "direct", null, List.of(me, other)));
        }
        return mine;
    }

    private static String service(StaffPost post) { return post == StaffPost.EXAMINATEUR ? "Examinateurs" : post.label(); }

    /** The first name with the post, or the post alone; numbered when several people would look the same. */
    private Map<String, Shown> shown(Team team, Instant now) {
        var shown = new HashMap<String, Shown>();
        var alike = new LinkedHashMap<Shown, List<Person>>();
        for (Person person : team.people.values()) {
            String name = name(person.account, now);
            alike.computeIfAbsent(name == null ? new Shown(person.label(), null) : new Shown(name, person.label()), any -> new ArrayList<>()).add(person);
        }
        alike.forEach((as, same) -> {
            same.sort(Comparator.comparing(Person::since).thenComparing(Person::account));
            for (int i = 0; i < same.size(); i++) shown.put(same.get(i).account, same.size() == 1 ? as : new Shown(as.by + " " + (i + 1), as.post));
        });
        return shown;
    }
    private String name(String account, Instant now) {
        Names given = names;
        if (given == null) return null;
        Named before = known.get(account);
        if (before != null && before.at.plus(NAME_FRESH).isAfter(now) && !before.at.isAfter(now)) return before.name;
        String name = given.of(UUID.fromString(account));
        name = name == null || name.isBlank() ? null : name.strip();
        known.put(account, new Named(name, now));
        return name;
    }

    // ---- Counting and showing ----

    /**
     * What somebody else wrote since this person read, by conversation, {@link #MOST_UNREAD} at most; nothing older than
     * {@code after}. Each conversation is read from its mark to its end only, however long it is.
     */
    private Map<String, Integer> unread(Person me, List<Conversation> mine, Instant until, long after) {
        var counts = new HashMap<String, Integer>();
        if (mine.isEmpty()) return counts;
        var read = new HashMap<String, Long>();
        jdbc.query("SELECT conversation_id,read_seq FROM team_message_reader WHERE gate_hash=? AND account_id=?", rs -> { read.put(rs.getString(1), rs.getLong(2)); }, gate, me.account);
        var parts = new ArrayList<String>();
        var values = new ArrayList<Object>();
        for (int i = 0; i < mine.size(); i++) {
            Conversation one = mine.get(i);
            Long mark = read.get(one.id);
            // What a group wrote before somebody arrived is not news to him. A private message always is; and a conversation
            // already opened has its own mark, which another post leaves where it is.
            Instant since = mark == null && !one.kind.equals("direct") ? me.since : Instant.EPOCH;
            parts.add("SELECT " + i + ",COUNT(*) FROM (SELECT 1 FROM team_message WHERE gate_hash=? AND conversation_id=? AND seq>? AND author_account_id<>? AND removed_at IS NULL "
                    + "AND created_at>=? AND created_at<=? LIMIT " + MOST_UNREAD + ") AS waiting" + i);
            values.addAll(List.of(gate, one.id, Math.max(after, mark == null ? 0 : mark), me.account, sql(since), sql(until)));
        }
        jdbc.query(String.join(" UNION ALL ", parts), rs -> { if (rs.getInt(2) > 0) counts.put(mine.get(rs.getInt(1)).id, rs.getInt(2)); }, values.toArray());
        return counts;
    }

    private Map<String, LastView> last(Person me, List<Conversation> mine, Map<String, Shown> shown) {
        var last = new HashMap<String, LastView>();
        if (mine.isEmpty()) return last;
        var values = new ArrayList<Object>(List.of(gate));
        mine.forEach(one -> values.add(one.id));
        jdbc.query("SELECT " + COLUMNS + " FROM team_message WHERE seq IN (SELECT MAX(seq) FROM team_message WHERE gate_hash=? AND conversation_id IN ("
                + String.join(",", java.util.Collections.nCopies(mine.size(), "?")) + ") GROUP BY conversation_id)", rs -> {
                    Row row = row(rs);
                    String text = text(row);
                    if (text != null) {
                        text = text.replace('\n', ' ');
                        // Never cut in the middle of a picture character.
                        if (text.length() > 120) text = text.substring(0, Character.isHighSurrogate(text.charAt(118)) ? 118 : 119) + "…";
                    }
                    last.put(row.conversation, new LastView(row.removedBy != null ? "removed" : row.kind, text, by(row, shown).by, row.author.equals(me.account), row.at));
                }, values.toArray());
        return last;
    }

    private static final String COLUMNS = "seq,id,conversation_id,author_account_id,kind,key_id,text_cipher,photo_width,photo_height,created_at,removed_by";
    private record Row(long seq, String id, String conversation, String author, String kind, String keyId, byte[] cipher, Integer width, Integer height, Instant at, String removedBy) { }
    private static Row row(java.sql.ResultSet rs) throws java.sql.SQLException {
        return new Row(rs.getLong(1), rs.getString(2), rs.getString(3), rs.getString(4), rs.getString(5), rs.getString(6), rs.getBytes(7),
                rs.getObject(8) == null ? null : rs.getInt(8), rs.getObject(9) == null ? null : rs.getInt(9), instant(rs.getObject(10, LocalDateTime.class)), rs.getString(11));
    }
    private static Shown by(Row row, Map<String, Shown> shown) { return shown.getOrDefault(row.author, new Shown(FORMER, null)); }
    /** Null for a picture, or a message taken back; empty when it cannot be read any more. */
    private String text(Row row) {
        if (row.cipher == null) return null;
        try { return new String(vault.decrypt(row.cipher, ProfileCrypto.aad(TEXT_AAD, gate, row.conversation, row.id, row.keyId)), StandardCharsets.UTF_8); }
        catch (RuntimeException unreadable) { return ""; }
    }
    private MessageView view(Row row, Person me, Map<String, Shown> shown, boolean replay) {
        Shown by = by(row, shown);
        boolean own = row.author.equals(me.account), removed = row.removedBy != null;
        return new MessageView(UUID.fromString(row.id), row.seq, by.by, by.post, own, removed ? "removed" : row.kind, text(row), removed ? null : row.width, removed ? null : row.height,
                row.at, row.removedBy, !removed && (own || me.founder), replay);
    }
    private MessageView message(String id, Seen seen, Instant now, boolean replay) {
        return view(jdbc.queryForObject("SELECT " + COLUMNS + " FROM team_message WHERE gate_hash=? AND id=?", (rs, n) -> row(rs), gate, id), seen.me, shown(seen.team, now), replay);
    }

    /** What stops a new message: it already arrived, or this person sends too many. Null: nothing. */
    private Out<MessageView> before(Seen seen, String request, String payload, Instant now, String kind) {
        var same = jdbc.query("SELECT id,payload_mac FROM team_message WHERE gate_hash=? AND request_mac=?", (rs, n) -> new String[] { rs.getString(1), rs.getString(2) }, gate, request);
        if (!same.isEmpty()) return same.getFirst()[1].equals(payload) ? new Out<>(message(same.getFirst()[0], seen, now, true), null)
                : new Out<MessageView>(null, AdminException.Code.IDEMPOTENCY_KEY_REUSED);
        boolean tooMany = sent(seen.me, now.minus(Duration.ofMinutes(1)), null) >= PER_MINUTE
                || sent(seen.me, now.minus(Duration.ofDays(1)), kind) >= (kind.equals("photo") ? PICTURES_A_DAY : TEXTS_A_DAY);
        return tooMany ? new Out<MessageView>(null, AdminException.Code.TOO_MANY_REQUESTS) : null;
    }
    private int sent(Person me, Instant since, String kind) {
        Integer sent = jdbc.queryForObject("SELECT COUNT(*) FROM team_message WHERE gate_hash=? AND author_account_id=? AND created_at>? AND kind=COALESCE(?,kind)", Integer.class,
                gate, me.account, sql(since), kind);
        return sent == null ? 0 : sent;
    }

    // ---- Helpers ----

    private <T> T with(char[] token, String client, char[] adminToken, BiFunction<AuthenticatedSession, AdminContext, Out<T>> operation) {
        Out<T> out = admin.withAdmin(token, client, adminToken, null, operation, code -> new Out<T>(null, code));
        if (out.refusal != null) throw new AdminException(out.refusal);
        return out.value;
    }
    private String id(String... who) {
        var fields = new ArrayList<>(List.of("conversation"));
        fields.addAll(List.of(who));
        ByteBuffer print = ByteBuffer.wrap(HexFormat.of().parseHex(mac(fields.toArray(String[]::new))));
        return new UUID(print.getLong() & ~0xF000L | 0x8000L, print.getLong() & 0x3FFFFFFFFFFFFFFFL | 0x8000000000000000L).toString();
    }
    private String mac(String... fields) {
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(macKey, "HmacSHA256"));
            mac.update(ProfileCrypto.aad("waka-team-chat-v1", gate));
            return HexFormat.of().formatHex(mac.doFinal(ProfileCrypto.aad(fields)));
        } catch (java.security.GeneralSecurityException impossible) { throw new IllegalStateException("TEAM_CHAT_KEY"); }
    }
    private static byte[] sha256(byte[] content) {
        try { return java.security.MessageDigest.getInstance("SHA-256").digest(content); }
        catch (java.security.NoSuchAlgorithmException impossible) { throw new IllegalStateException("SHA-256"); }
    }
    /** Marks that would show a text in another order than written. */
    private static boolean reorders(int c) { return c >= 0x202A && c <= 0x202E || c >= 0x2066 && c <= 0x2069; }
    private static AdminException invalid() { return new AdminException(AdminException.Code.INVALID_REQUEST); }
    private static Instant micros(Instant value) { return value.truncatedTo(ChronoUnit.MICROS); }
    private static LocalDateTime sql(Instant value) { return LocalDateTime.ofInstant(value, ZoneOffset.UTC); }
    private static Instant instant(LocalDateTime value) { return value.toInstant(ZoneOffset.UTC); }
    @Override public String toString() { return "TeamChat[REDACTED]"; }
}

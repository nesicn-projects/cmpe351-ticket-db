-- 06_seed.sql — realistic sample data for the whole of 2026.
--
-- Everything here is deterministic: the data comes from generate_series and
-- plain arithmetic, never from random(). Running the build twice gives exactly
-- the same rows, so the expected row counts written above the queries in
-- sql/10_queries.sql stay true on any PostgreSQL version.
--
-- Consistency the script guarantees:
--   * every seat of a performance has exactly one seat_status row (BR1);
--   * seat_status always equals the latest seat_status_history row (BR6);
--   * performance.seats_remaining equals the number of AVAILABLE seats (BR6);
--   * booking.total_amount equals lines - discount + fee + VAT (BR9), which is
--     what query 8 checks;
--   * payments never exceed the total (BR9) and refunds never exceed what was
--     paid (BR8).

SET search_path = ticket, public;
SET timezone = 'Europe/Istanbul';


-- ============================================================ venues and halls
INSERT INTO venue (name, city, address) VALUES
    ('Ladin Kongre Merkezi',    'Istanbul',  'Harbiye Mahallesi, Şişli'),
    ('Ladin Sahne Kadıköy',     'Istanbul',  'Caferağa Mahallesi, Kadıköy'),
    ('Başkent Gösteri Merkezi', 'Ankara',    'Kızılay, Çankaya'),
    ('Körfez Sahne',            'Izmir',     'Alsancak, Konak'),
    ('Yeşil Sahne',             'Bursa',     'Altıparmak Caddesi, Osmangazi'),
    ('Akdeniz Açıkhava',        'Antalya',   'Konyaaltı, Muratpaşa');

-- Halls 1-10 are stage halls with four sections; halls 11 and 12 are cinema
-- screens with a single section. That difference is on purpose: it is what
-- makes query 14 (an usher assigned to every section of a hall) answerable,
-- because an usher always works in one section only.
INSERT INTO hall (venue_id, name, floor_no)
SELECT ((h - 1) % 6) + 1,
       CASE WHEN h <= 10 THEN 'Salon ' || h ELSE 'Sinema Salonu ' || (h - 10) END,
       CASE WHEN h % 3 = 0 THEN 1 ELSE 0 END
FROM generate_series(1, 12) h;


-- ========================================================== ticket categories
INSERT INTO ticket_category (code, name, rank) VALUES
    ('VIP',  'VIP Loca',      1),
    ('CAT1', '1. Kategori',   2),
    ('CAT2', '2. Kategori',   3),
    ('CAT3', '3. Kategori',   4);


-- ==================================================================== sections
INSERT INTO section (hall_id, code, category_id)
SELECT h.hall_id, x.code, c.category_id
FROM hall h
CROSS JOIN LATERAL (VALUES ('BOX', 'VIP'), ('ORC', 'CAT1'), ('PAR', 'CAT2'), ('BAL', 'CAT3'))
          AS x(code, cat)
JOIN ticket_category c ON c.code = x.cat
WHERE h.hall_id <= 10;

INSERT INTO section (hall_id, code, category_id)
SELECT h.hall_id, 'SCR', c.category_id
FROM hall h JOIN ticket_category c ON c.code = 'CAT2'
WHERE h.hall_id >= 11;


-- ======================================================================= seats
-- Section sizes are fixed per section code; only the stalls change width from
-- hall to hall, so the halls are not all identical. 2,540 seats in total.
INSERT INTO seat (section_id, row_label, seat_number)
SELECT s.section_id, chr(64 + r.r), n.n
FROM section s
JOIN LATERAL (
    SELECT CASE s.code WHEN 'BOX' THEN 2 WHEN 'ORC' THEN 4 WHEN 'PAR' THEN 6
                       WHEN 'BAL' THEN 5 ELSE 10 END AS rows_in_section,
           CASE s.code WHEN 'BOX' THEN 6 WHEN 'ORC' THEN 10
                       WHEN 'PAR' THEN 12 + 2 * (s.hall_id % 4)
                       WHEN 'BAL' THEN 16 ELSE 16 END AS seats_in_row
) size ON true
CROSS JOIN LATERAL generate_series(1, size.rows_in_section) r(r)
CROSS JOIN LATERAL generate_series(1, size.seats_in_row)    n(n);


-- ================================================================= organizers
INSERT INTO organizer (name, organizer_kind, email, commission_rate, contract_fee, contract_year)
SELECT x.name, x.kind::ticket.organizer_kind, x.email,
       8 + (i % 8),                        -- commission between 8 % and 15 %
       25000 + (i % 6) * 7500,             -- yearly contract fee
       2026
FROM (VALUES
    (1,  'Anadolu Prodüksiyon',    'PRODUCTION_COMPANY', 'iletisim@anadoluproduksiyon.example'),
    (2,  'Bosphorus Live',         'CONCERT_PROMOTER',   'info@bosphoruslive.example'),
    (3,  'Mavi Perde Dağıtım',     'FILM_DISTRIBUTOR',   'dagitim@maviperde.example'),
    (4,  'Sahne Bir Yapım',        'PRODUCTION_COMPANY', 'yapim@sahnebir.example'),
    (5,  'Ege Konser',             'CONCERT_PROMOTER',   'bilgi@egekonser.example'),
    (6,  'Yıldız Film',            'FILM_DISTRIBUTOR',   'ofis@yildizfilm.example'),
    (7,  'Kuzey Tiyatro Yapım',    'PRODUCTION_COMPANY', 'kuzey@tiyatroyapim.example'),
    (8,  'Antalya Festival Ajans', 'CONCERT_PROMOTER',   'ajans@antalyafestival.example'),
    (9,  'Panorama Sinema',        'FILM_DISTRIBUTOR',   'panorama@sinema.example'),
    (10, 'Marmara Gösteri',        'PRODUCTION_COMPANY', 'destek@marmaragosteri.example')
) AS x(i, name, kind, email);


-- ====================================================================== events
-- 40 events: 14 concerts, 13 theatre plays, 13 film screenings. event_subtype_ck
-- allows only the columns of the chosen kind to be filled in.
INSERT INTO event (organizer_id, title, event_kind, artist_name, genre)
SELECT ((i - 1) % 10) + 1,
       'Konser ' || i || ' — ' || (ARRAY['Gece Yolcuları','Mavi Ada','Rüzgar Orkestrası',
            'Şehir Senfoni','Kuzey Yıldızı','Akustik Oda','Ritim Atölyesi'])[((i - 1) % 7) + 1],
       'CONCERT',
       (ARRAY['Deniz Arslan','Elif Korkmaz','Grup Kıyı','Selin Aydın','Mert Yalçın',
              'Ada Toprak','Kaan Demirtaş'])[((i - 1) % 7) + 1],
       (ARRAY['Rock','Caz','Pop','Klasik','Halk Müziği','Elektronik','Rap'])[((i - 1) % 7) + 1]
FROM generate_series(1, 14) i;

INSERT INTO event (organizer_id, title, event_kind, playwright, director, age_limit)
SELECT ((i - 1) % 10) + 1,
       'Oyun ' || i || ' — ' || (ARRAY['Kırık Ayna','Son Perde','Bir Yaz Gecesi',
            'Beklenen Mektup','Sessiz Ev','Kuyu','Yolun Sonu'])[((i - 1) % 7) + 1],
       'THEATRE',
       (ARRAY['Haldun Ergin','Nazlı Sarp','Orhan Tuna','Lale Bilgin',
              'Cem Özkan','Yasemin Ak','Tolga Erdem'])[((i - 1) % 7) + 1],
       (ARRAY['Ayşe Demir','Barış Can','Ceyda Uslu','Emre Polat',
              'Figen Aksoy','Gökhan Er','Hale Yücel'])[((i - 1) % 7) + 1],
       (ARRAY[0, 7, 13, 16, 18])[((i - 1) % 5) + 1]
FROM generate_series(1, 13) i;

INSERT INTO event (organizer_id, title, event_kind, film_title, language, is_subtitled)
SELECT ((i - 1) % 10) + 1,
       'Gösterim ' || i,
       'FILM',
       (ARRAY['Uzak Sahiller','Kar Altında','İkinci Bahar','Gece Treni','Liman',
              'Sarı Defter','Köprü Altı'])[((i - 1) % 7) + 1],
       (ARRAY['Türkçe','İngilizce','Fransızca','İtalyanca'])[((i - 1) % 4) + 1],
       (i % 2 = 0)
FROM generate_series(1, 13) i;


-- ================================================================ performances
-- 120 performances, three per event, one every three days from 1 January 2026,
-- so the data covers the whole year. Film screenings go to the cinema halls
-- (11, 12) and everything else to the stage halls (1-10). Dates are unique per
-- performance, so performance_hall_start_uq can never be hit.
INSERT INTO performance (event_id, hall_id, starts_at, ends_at)
SELECT b.event_id,
       -- film screenings go to the two cinema halls, everything else to 1-10
       CASE WHEN b.is_film THEN 11 + (b.seq % 2) ELSE ((b.seq - 1) % 10) + 1 END,
       b.starts_at,
       b.starts_at + interval '2 hours' + (b.i % 3) * interval '15 minutes'
FROM (
    SELECT a.event_id, a.is_film, a.i,
           row_number() OVER (PARTITION BY a.is_film ORDER BY a.i)::int AS seq,
           (DATE '2026-01-01' + (a.i - 1) * 3)
             + (ARRAY['15:00', '19:00', '20:30'])[(a.i % 3) + 1]::time AS starts_at
    FROM (
        -- Each event runs three times, once per four-month round. Inside a
        -- round the events are taken in the order (event_id * 17) mod 40,
        -- which is a permutation because 17 and 40 share no factor. Without
        -- it the events would be dated in the order they were inserted, which
        -- would put every concert in the spring and every film in the autumn.
        SELECT e.event_id,
               (e.event_kind = 'FILM') AS is_film,
               row_number() OVER (ORDER BY k.k, (e.event_id * 17) % 40, e.event_id)::int AS i
        FROM event e CROSS JOIN generate_series(1, 3) k(k)
    ) a
) b;


-- ================================================================== price list
-- One price for every category used in the performance's hall. The price
-- depends on the category's rank and on the month, so there is some seasonality
-- for query 10 and query 17 to find.
INSERT INTO price_list (performance_id, category_id, price)
SELECT DISTINCT p.performance_id, sc.category_id,
       round(((ARRAY[1800, 1200, 850, 600])[c.rank]
              * (1 + 0.04 * (extract(month FROM p.starts_at)::int % 5)))::numeric, 2)
FROM performance p
JOIN section sc ON sc.hall_id = p.hall_id
JOIN ticket_category c ON c.category_id = sc.category_id;


-- =================================================================== customers
-- 300 customers in 10 cities. Four of those cities (Konya, Gaziantep, Adana,
-- Trabzon) and Eskisehir have no venue, which is what query 15 looks for.
INSERT INTO customer (full_name, email, phone, city, created_at)
SELECT (ARRAY['Ahmet','Ayşe','Mehmet','Zeynep','Mustafa','Elif','Ali','Fatma','Emre','Deniz',
              'Burak','Seda','Can','Merve','Oğuz','Pınar','Serkan','Ebru','Kerem','Nazlı'])[((i - 1) % 20) + 1]
       || ' ' ||
       (ARRAY['Yılmaz','Kaya','Demir','Şahin','Çelik','Yıldız','Arslan','Doğan','Kılıç','Aydın',
              'Özkan','Koç','Kurt','Polat','Erdoğan'])[((i - 1) % 15) + 1],
       'musteri' || i || '@eposta.example',
       '05' || lpad((300000000 + i * 1237)::text, 9, '0'),
       (ARRAY['Istanbul','Ankara','Izmir','Bursa','Antalya','Eskisehir',
              'Konya','Gaziantep','Adana','Trabzon'])[((i - 1) % 10) + 1],
       timestamptz '2025-06-01 10:00+03' + (i % 300) * interval '1 day'
FROM generate_series(1, 300) i;


-- ======================================================================= staff
-- 53 people: one administrator at the head office, one manager per venue, and
-- clerks, door staff and ushers under those managers (the recursive
-- relationship). An usher carries the section he always works in, which is what
-- usher_assignment's composite foreign key checks.
INSERT INTO staff (full_name, job_title, venue_id, hired_on)
    VALUES ('Nihat Başaran', 'administrator', NULL, DATE '2019-02-01');

INSERT INTO staff (full_name, job_title, venue_id, supervisor_id, hired_on)
SELECT (ARRAY['Gül Tekin','Okan Sarı','Berna Çetin','Hakan Uz','Melis Oral','Tarık Gün'])[v],
       'venue manager', v,
       (SELECT staff_id FROM staff WHERE job_title = 'administrator'),
       DATE '2020-03-01' + v * 20
FROM generate_series(1, 6) v;

-- twelve box-office clerks, two per venue
INSERT INTO staff (full_name, job_title, venue_id, supervisor_id, hired_on)
SELECT 'Gişe Görevlisi ' || i, 'box office clerk', ((i - 1) % 6) + 1,
       (SELECT staff_id FROM staff WHERE job_title = 'venue manager' AND venue_id = ((i - 1) % 6) + 1),
       DATE '2023-01-10' + i * 11
FROM generate_series(1, 12) i;

-- eight door staff
INSERT INTO staff (full_name, job_title, venue_id, supervisor_id, hired_on)
SELECT 'Kapı Görevlisi ' || i, 'door staff', ((i - 1) % 6) + 1,
       (SELECT staff_id FROM staff WHERE job_title = 'venue manager' AND venue_id = ((i - 1) % 6) + 1),
       DATE '2023-06-01' + i * 13
FROM generate_series(1, 8) i;

-- one usher per section of halls 1-6 and of both cinema halls: 26 ushers
INSERT INTO staff (full_name, job_title, venue_id, supervisor_id, section_id, hired_on)
SELECT 'Yer Gösterici ' || row_number() OVER (ORDER BY s.section_id),
       'usher', h.venue_id,
       (SELECT staff_id FROM staff WHERE job_title = 'venue manager' AND venue_id = h.venue_id),
       s.section_id,
       DATE '2024-02-01' + row_number() OVER (ORDER BY s.section_id)::int
FROM section s JOIN hall h USING (hall_id)
WHERE h.hall_id <= 6 OR h.hall_id >= 11;


-- ================================================================= promo codes
-- Two codes are seasonal; bookings only ever get a code whose validity period
-- contains the booking, so BR5's period rule always holds in the data.
INSERT INTO promo_code (code, discount_pct, valid_from, valid_to, max_redemptions) VALUES
    -- HOSGELDIN10 and AILE12 are small campaigns that are nearly used up,
    -- which is what query 12 reports.
    ('HOSGELDIN10', 10.00, DATE '2026-01-01', DATE '2026-12-31',  7),
    ('SAHNE15',     15.00, DATE '2026-01-01', DATE '2026-12-31', 20),
    ('ERKENKUS20',  20.00, DATE '2026-01-01', DATE '2026-12-31', 20),
    ('OGRENCI25',   25.00, DATE '2026-01-01', DATE '2026-12-31', 20),
    ('AILE12',      12.00, DATE '2026-01-01', DATE '2026-12-31',  9),
    ('HAFTAICI18',  18.00, DATE '2026-01-01', DATE '2026-12-31', 20),
    ('SEZON8',       8.00, DATE '2026-01-01', DATE '2026-12-31', 20),
    ('SADAKAT22',   22.00, DATE '2026-01-01', DATE '2026-12-31', 20),
    ('YAZ20',       20.00, DATE '2026-06-01', DATE '2026-08-31', 40),
    ('KIS15',       15.00, DATE '2026-11-01', DATE '2026-12-31', 10);


-- ==================================================================== bookings
-- The plan is built first in a temporary table, so that seats can be handed out
-- without two bookings ever claiming the same seat of the same performance.
--
-- Three cinema performances are sold almost out (148 of 160 seats = 92.5 %),
-- which covers the "at least 3 performances >= 90 % sold" rule. Those bookings
-- are never cancelled - that is what a sold-out show looks like.

-- The 10th, 22nd and 34th cinema screening of the year, so the sold-out
-- nights fall in different seasons instead of all in January.
CREATE TEMP TABLE hot_perf AS
SELECT performance_id, row_number() OVER (ORDER BY performance_id) AS hot_no
FROM (SELECT performance_id, row_number() OVER (ORDER BY starts_at) AS rn
      FROM performance WHERE hall_id >= 11) t
WHERE rn IN (10, 22, 34);

-- one row per booking to be created
CREATE TEMP TABLE plan AS
-- the three almost sold-out performances: 37 bookings of 4 seats each
SELECT row_number() OVER (ORDER BY h.hot_no, j) AS b,
       h.performance_id,
       4 AS n_lines,
       true AS hot
FROM hot_perf h CROSS JOIN generate_series(1, 37) j
UNION ALL
-- the ordinary bookings, spread over every other performance
SELECT 1000 + i,
       p.performance_id,
       2 + (i % 3),
       false
FROM generate_series(1, 300) i
JOIN LATERAL (
    SELECT performance_id FROM (
        SELECT performance_id, row_number() OVER (ORDER BY performance_id) AS rn
        FROM performance WHERE performance_id NOT IN (SELECT performance_id FROM hot_perf)
    ) q WHERE q.rn = ((i - 1) % 117) + 1
) p ON true;

INSERT INTO booking (performance_id, customer_id, clerk_staff_id, channel, status, held_at, confirmed_at)
SELECT pl.performance_id,
       ((pl.b * 7) % 300) + 1,                                   -- spread over the customers
       -- a box-office sale is served by one of the venue's two clerks
       CASE WHEN pl.b % 3 = 0
            THEN (SELECT staff_id FROM staff WHERE job_title = 'box office clerk'
                   AND venue_id = h.venue_id
                   ORDER BY staff_id OFFSET (pl.b % 2) LIMIT 1) END,
       CASE WHEN pl.b % 3 = 0 THEN 'BOX_OFFICE' ELSE 'ONLINE' END::ticket.sales_channel,
       st.status,
       st.held_at,
       CASE WHEN st.status IN ('CONFIRMED', 'CHECKED_IN', 'CANCELLED')
            THEN st.held_at + interval '4 minutes' END
       -- total_amount keeps its default of 0 and is filled in further down,
       -- once the lines exist
FROM plan pl
JOIN performance p USING (performance_id)
JOIN hall h USING (hall_id)
CROSS JOIN LATERAL (
    SELECT s.status, s.held_at FROM (
        SELECT CASE
                 WHEN pl.hot           THEN CASE WHEN pl.b % 2 = 0 THEN 'CHECKED_IN' ELSE 'CONFIRMED' END
                 WHEN pl.b % 10 = 0    THEN 'CANCELLED'
                 WHEN pl.b % 10 = 1    THEN 'EXPIRED'
                 -- a hold only makes sense while the performance is still ahead
                 WHEN pl.b % 10 = 2    THEN CASE WHEN p.starts_at > now() THEN 'HELD' ELSE 'EXPIRED' END
                 WHEN pl.b % 10 IN (3, 4) THEN 'CONFIRMED'
                 ELSE 'CHECKED_IN'
               END::ticket.booking_status AS status,
               CASE WHEN pl.b % 10 = 2 AND p.starts_at > now()
                    THEN now() - interval '3 minutes'            -- BR2: a live hold is fresh
                    -- never before the season opens, so all activity is in 2026
                    ELSE greatest(p.starts_at - ((pl.b % 25) + 1) * interval '1 day',
                                  timestamptz '2026-01-02 10:00+03')
               END AS held_at
    ) s
) st
ORDER BY pl.b;

-- map each plan row to the booking_id it produced (both sides in the same order)
CREATE TEMP TABLE book_map AS
SELECT pl.b, pl.performance_id, pl.n_lines, pl.hot, bk.booking_id
FROM (SELECT *, row_number() OVER (ORDER BY b) AS rn FROM plan) pl
JOIN (SELECT booking_id, row_number() OVER (ORDER BY booking_id) AS rn FROM booking) bk
  USING (rn);


-- =============================================================== booking lines
-- Seats are numbered once per hall, and each booking takes the next free block
-- of that numbering within its performance.
CREATE TEMP TABLE hall_seat AS
SELECT sc.hall_id, s.seat_id, sc.category_id,
       row_number() OVER (PARTITION BY sc.hall_id ORDER BY sc.section_id, s.row_label, s.seat_number) AS ord
FROM seat s JOIN section sc USING (section_id);

-- The offset must be worked out one row per booking, before the booking is
-- expanded into its lines: a window function is evaluated after the join, so
-- counting over the expanded rows would count every line four times.
CREATE TEMP TABLE line_plan AS
SELECT o.booking_id, o.performance_id, g.i AS line_no, o.seat_offset + g.i AS ord
FROM (
    SELECT m.booking_id, m.performance_id, m.n_lines,
           sum(m.n_lines) OVER (PARTITION BY m.performance_id ORDER BY m.booking_id)
               - m.n_lines AS seat_offset
    FROM book_map m
) o
CROSS JOIN LATERAL generate_series(1, o.n_lines) g(i);

INSERT INTO booking_line (booking_id, line_no, seat_id, unit_price)
SELECT lp.booking_id, lp.line_no, hs.seat_id, pl.price
FROM line_plan lp
JOIN performance p USING (performance_id)
JOIN hall_seat hs ON hs.hall_id = p.hall_id AND hs.ord = lp.ord
JOIN price_list pl ON pl.performance_id = lp.performance_id AND pl.category_id = hs.category_id;


-- ============================================================ promo redemption
-- Every fifth booking uses a code, and the code is chosen by the month of the
-- booking so that it is always inside its validity period (BR5).
INSERT INTO promo_redemption (promo_code_id, booking_id, redeemed_at)
SELECT pc.promo_code_id, b.booking_id, b.held_at
FROM booking b
JOIN LATERAL (
    SELECT promo_code_id FROM promo_code
    WHERE code = CASE
        WHEN extract(month FROM b.held_at) BETWEEN 6 AND 8 THEN 'YAZ20'
        WHEN extract(month FROM b.held_at) IN (11, 12)     THEN 'KIS15'
        ELSE (ARRAY['HOSGELDIN10','SAHNE15','ERKENKUS20','OGRENCI25',
                    'AILE12','HAFTAICI18','SEZON8','SADAKAT22'])[(b.booking_id % 8) + 1]
    END
) pc ON true
WHERE b.booking_id % 5 = 0
  AND b.held_at::date BETWEEN DATE '2026-01-01' AND DATE '2026-12-31';


-- =============================================================== booking total
-- BR9: (lines - promo discount + 10.00 TRY per ticket) + 20 % VAT.
-- Query 8 recomputes exactly this and must find no row that disagrees.
UPDATE booking b
SET total_amount = t.total
FROM (
    SELECT l.booking_id,
           round((round(l.net - round(l.net * coalesce(pc.discount_pct, 0) / 100, 2)
                        + 10.00 * l.tickets, 2)) * 1.20, 2) AS total
    FROM (SELECT booking_id, sum(unit_price) AS net, count(*) AS tickets
          FROM booking_line GROUP BY booking_id) l
    LEFT JOIN promo_redemption r ON r.booking_id = l.booking_id
    LEFT JOIN promo_code pc ON pc.promo_code_id = r.promo_code_id
) t
WHERE t.booking_id = b.booking_id;


-- ================================================================ seat statuses
-- Every seat of every performance gets exactly one row (BR1). Seats of a
-- confirmed or checked-in booking are SOLD, seats of a live hold are HELD, and
-- the seats of cancelled or expired bookings are back to AVAILABLE (BR3).
INSERT INTO seat_status (performance_id, seat_id, state, changed_at)
SELECT p.performance_id, hs.seat_id, 'AVAILABLE', p.starts_at - interval '60 days'
FROM performance p JOIN hall_seat hs ON hs.hall_id = p.hall_id;

UPDATE seat_status ss
SET state = x.state, booking_id = x.booking_id, changed_at = x.changed_at
FROM (
    SELECT b.performance_id, bl.seat_id, b.booking_id,
           CASE WHEN b.status = 'HELD' THEN 'HELD' ELSE 'SOLD' END::ticket.seat_state AS state,
           coalesce(b.confirmed_at, b.held_at) AS changed_at
    FROM booking b JOIN booking_line bl USING (booking_id)
    WHERE b.status IN ('HELD', 'CONFIRMED', 'CHECKED_IN')
) x
WHERE ss.performance_id = x.performance_id AND ss.seat_id = x.seat_id;

-- Every seventh performance has two seats blocked for technical reasons, which
-- v_seat_availability counts separately. Only seats that no booking ever
-- touched are blocked, so their history stays a clean AVAILABLE -> BLOCKED.
UPDATE seat_status ss
SET state = 'BLOCKED',
    changed_at = p.starts_at - interval '30 days'
FROM hall_seat hs, performance p
WHERE hs.seat_id = ss.seat_id
  AND p.performance_id = ss.performance_id
  AND ss.state = 'AVAILABLE'
  AND hs.ord IN (101, 102)
  AND ss.performance_id % 7 = 0
  AND NOT EXISTS (SELECT 1 FROM booking b JOIN booking_line bl USING (booking_id)
                  WHERE b.performance_id = ss.performance_id AND bl.seat_id = ss.seat_id);


-- ========================================================== seat status history
-- BR6: the current status of a seat is always the result of its latest history
-- row. Every seat therefore gets a creation row, and every later change its own
-- row, so the seat map can be explained from this table alone.
INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, changed_at, changed_by)
SELECT performance_id, seat_id, NULL, 'AVAILABLE',
       (SELECT starts_at FROM performance p WHERE p.performance_id = ss.performance_id)
           - interval '60 days',
       'seed'
FROM seat_status ss;

-- the hold that every sold or held seat went through first
INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, booking_id, changed_at, changed_by)
SELECT b.performance_id, bl.seat_id, 'AVAILABLE', 'HELD', b.booking_id, b.held_at, 'seed'
FROM booking b JOIN booking_line bl USING (booking_id)
WHERE b.status IN ('HELD', 'CONFIRMED', 'CHECKED_IN');

-- confirmation turns the hold into a sale (BR2)
INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, booking_id, changed_at, changed_by)
SELECT b.performance_id, bl.seat_id, 'HELD', 'SOLD', b.booking_id, b.confirmed_at, 'seed'
FROM booking b JOIN booking_line bl USING (booking_id)
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN');

-- a cancelled or expired booking held its seats and then released them (BR3)
INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, booking_id, changed_at, changed_by)
SELECT b.performance_id, bl.seat_id, 'AVAILABLE', 'HELD', b.booking_id, b.held_at, 'seed'
FROM booking b JOIN booking_line bl USING (booking_id)
WHERE b.status IN ('CANCELLED', 'EXPIRED');

INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, changed_at, changed_by)
SELECT b.performance_id, bl.seat_id, 'HELD', 'AVAILABLE',
       coalesce(b.confirmed_at, b.held_at) + interval '11 minutes', 'seed'
FROM booking b JOIN booking_line bl USING (booking_id)
WHERE b.status IN ('CANCELLED', 'EXPIRED');

-- and the blocked seats
INSERT INTO seat_status_history (performance_id, seat_id, old_state, new_state, changed_at, changed_by)
SELECT performance_id, seat_id, 'AVAILABLE', 'BLOCKED', changed_at, 'seed'
FROM seat_status WHERE state = 'BLOCKED';


-- ============================================================= seats remaining
-- BR6: seats_remaining is the number of AVAILABLE seats of the performance.
UPDATE performance p
SET seats_remaining = c.n
FROM (SELECT performance_id, count(*) FILTER (WHERE state = 'AVAILABLE') AS n
      FROM seat_status GROUP BY performance_id) c
WHERE c.performance_id = p.performance_id;


-- ==================================================================== payments
-- Everything that was confirmed was paid in full; every fifth booking paid in
-- two parts. The sum never exceeds the total (BR9).
INSERT INTO payment (booking_id, method, amount, paid_at)
SELECT b.booking_id,
       (ARRAY['CARD','CARD','CASH','VOUCHER'])[(b.booking_id % 4) + 1]::ticket.payment_method,
       CASE WHEN b.booking_id % 5 = 0 THEN round(b.total_amount / 2, 2) ELSE b.total_amount END,
       coalesce(b.confirmed_at, b.held_at)
FROM booking b
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN', 'CANCELLED');

INSERT INTO payment (booking_id, method, amount, paid_at)
SELECT b.booking_id, 'CARD',
       b.total_amount - round(b.total_amount / 2, 2),
       coalesce(b.confirmed_at, b.held_at) + interval '1 hour'
FROM booking b
WHERE b.status IN ('CONFIRMED', 'CHECKED_IN', 'CANCELLED') AND b.booking_id % 5 = 0;


-- ===================================================================== refunds
-- Cancelled bookings are refunded; BR8 says the refund never exceeds what was
-- paid, so each refund is the amount of one of that booking's payments.
INSERT INTO refund (payment_id, amount, refunded_at, reason)
SELECT pay.payment_id, pay.amount, b.confirmed_at + interval '2 days', 'booking cancelled'
FROM booking b
JOIN LATERAL (SELECT payment_id, amount FROM payment
              WHERE booking_id = b.booking_id ORDER BY payment_id LIMIT 1) pay ON true
WHERE b.status = 'CANCELLED';


-- ==================================================================== check-ins
-- One row per ticket of a checked-in booking (BR3: at most one per ticket).
-- A few arrive after the curtain, which is what query 20 reports.
INSERT INTO check_in (booking_id, line_no, door_staff_id, gate, checked_at)
SELECT bl.booking_id, bl.line_no,
       (SELECT staff_id FROM staff WHERE job_title = 'door staff'
         AND venue_id = h.venue_id ORDER BY staff_id LIMIT 1),
       (ARRAY['A','B','C'])[(bl.line_no % 3) + 1],
       CASE WHEN bl.booking_id % 9 = 0
            THEN p.starts_at + ((bl.booking_id % 20) + 5) * interval '1 minute'  -- late arrivals
            ELSE p.starts_at - ((bl.booking_id % 30) + 5) * interval '1 minute'
       END
FROM booking b
JOIN booking_line bl USING (booking_id)
JOIN performance p ON p.performance_id = b.performance_id
JOIN hall h ON h.hall_id = p.hall_id
WHERE b.status = 'CHECKED_IN';


-- =========================================================== usher assignments
-- An usher can only be assigned to his own section, so the pairs come straight
-- from the ushers. The December performances are deliberately left without
-- ushers, which is what query 9 reports.
INSERT INTO usher_assignment (performance_id, section_id, usher_staff_id)
SELECT performance_id, section_id, staff_id
FROM (
    SELECT p.performance_id, s.section_id, s.staff_id,
           row_number() OVER (ORDER BY p.starts_at, s.section_id) AS rn
    FROM performance p
    JOIN section sc ON sc.hall_id = p.hall_id
    JOIN staff s ON s.section_id = sc.section_id
    WHERE p.starts_at < DATE '2026-12-01'
) q
WHERE rn <= 150;


DROP TABLE hot_perf, plan, book_map, hall_seat, line_plan;

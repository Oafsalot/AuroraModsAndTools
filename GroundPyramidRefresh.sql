WITH
params AS (
  SELECT
    141 AS GameID,
    792 AS RaceID
),

-- Rank IDs
rank_ids AS (
  SELECT
    MAX(CASE WHEN RankName = 'Field Marshal'      THEN RankID END) AS Rank_FM,
    MAX(CASE WHEN RankName = 'General'            THEN RankID END) AS Rank_GEN,
    MAX(CASE WHEN RankName = 'Lieutenant-General' THEN RankID END) AS Rank_LTG,
    MAX(CASE WHEN RankName = 'Major-General'      THEN RankID END) AS Rank_MG,
    MAX(CASE WHEN RankName = 'Brigadier'          THEN RankID END) AS Rank_BG,
    MAX(CASE WHEN RankName = 'Colonel'            THEN RankID END) AS Rank_COL,
    MAX(CASE WHEN RankName = 'Lieutenant Colonel' THEN RankID END) AS Rank_LTC
  FROM FCT_Ranks r
  CROSS JOIN params p
  WHERE r.GameID = p.GameID
    AND r.RaceID = p.RaceID
),

-- Bonus IDs (description lookup, with hardcoded fallback IDs used below)
bonus_ids AS (
  SELECT
    MAX(CASE WHEN Description = 'Ground Combat Offence'   THEN BonusID END) AS Bonus_GCO,
    MAX(CASE WHEN Description = 'Ground Combat Defence'   THEN BonusID END) AS Bonus_GCD,
    MAX(CASE WHEN Description = 'Ground Combat Manoeuvre' THEN BonusID END) AS Bonus_GCM,
    MAX(CASE WHEN Description = 'Ground Combat Training'  THEN BonusID END) AS Bonus_GCT,
    MAX(CASE WHEN Description = 'Ground Combat Artillery' THEN BonusID END) AS Bonus_GCA
  FROM DIM_CommanderBonusType
),

-- Score officers
scores AS (
  SELECT
    c.CommanderID,

    COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCO FROM bonus_ids), 30) THEN b.BonusValue END), 0) AS GCO,
    COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCD FROM bonus_ids), 10) THEN b.BonusValue END), 0) AS GCD,
    COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCM FROM bonus_ids), 32) THEN b.BonusValue END), 0) AS GCM,
    COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCT FROM bonus_ids), 12) THEN b.BonusValue END), 0) AS GCT,
    COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCA FROM bonus_ids), 31) THEN b.BonusValue END), 0) AS GCA,

    COALESCE(SUM(b.BonusValue), 0) AS TotalScore,

    ( 5.0 * COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCO FROM bonus_ids), 30) THEN b.BonusValue END), 0)
    + 4.0 * COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCD FROM bonus_ids), 10) THEN b.BonusValue END), 0)
    + 3.0 * COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCM FROM bonus_ids), 32) THEN b.BonusValue END), 0)
    + 2.0 * COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCT FROM bonus_ids), 12) THEN b.BonusValue END), 0)
    + 1.0 * COALESCE(MAX(CASE WHEN b.BonusID = COALESCE((SELECT Bonus_GCA FROM bonus_ids), 31) THEN b.BonusValue END), 0)
    ) AS UsefulScore

  FROM FCT_Commander c
  CROSS JOIN params p
  LEFT JOIN FCT_CommanderBonuses b
    ON b.GameID = c.GameID
   AND b.CommanderID = c.CommanderID

  WHERE
    c.GameID = p.GameID
    AND c.RaceID = p.RaceID
    AND c.CommanderType = 1
    AND c.Deceased = 0
    AND c.RetireStatus = 0

  GROUP BY c.CommanderID
),

-- Eligible population size for dynamic bucket scaling
totals AS (
  SELECT COUNT(*) AS CommanderCount
  FROM scores
),

-- Dynamic cumulative boundaries using the original 1270-shape pyramid
bounds AS (
  SELECT
    CommanderCount,
    (CommanderCount * 10   + 1269) / 1270 AS b_fm,
    (CommanderCount * 30   + 1269) / 1270 AS b_gen,
    (CommanderCount * 70   + 1269) / 1270 AS b_ltg,
    (CommanderCount * 150  + 1269) / 1270 AS b_mg,
    (CommanderCount * 310  + 1269) / 1270 AS b_bg,
    (CommanderCount * 630  + 1269) / 1270 AS b_col,
    CommanderCount AS b_ltc
  FROM totals
),

-- Rank by score
ranked AS (
  SELECT
    s.CommanderID,
    ROW_NUMBER() OVER (
      ORDER BY s.UsefulScore DESC, s.TotalScore DESC, s.CommanderID
    ) AS rn
  FROM scores s
),

-- 1270 pyramid
promotions AS (
  SELECT
    r.CommanderID,
    CASE
      WHEN r.rn <= bd.b_fm  THEN (SELECT Rank_FM  FROM rank_ids)
      WHEN r.rn <= bd.b_gen THEN (SELECT Rank_GEN FROM rank_ids)
      WHEN r.rn <= bd.b_ltg THEN (SELECT Rank_LTG FROM rank_ids)
      WHEN r.rn <= bd.b_mg  THEN (SELECT Rank_MG  FROM rank_ids)
      WHEN r.rn <= bd.b_bg  THEN (SELECT Rank_BG  FROM rank_ids)
      WHEN r.rn <= bd.b_col THEN (SELECT Rank_COL FROM rank_ids)
      WHEN r.rn <= bd.b_ltc THEN (SELECT Rank_LTC FROM rank_ids)
      ELSE NULL
    END AS NewRankID
  FROM ranked r
  CROSS JOIN bounds bd
  WHERE r.rn <= bd.CommanderCount
)

-- Apply update
UPDATE FCT_Commander
SET RankID = (
  SELECT p.NewRankID
  FROM promotions p
  WHERE p.CommanderID = FCT_Commander.CommanderID
)
WHERE CommanderID IN (SELECT CommanderID FROM promotions)
AND GameID = (SELECT GameID FROM params)
AND RaceID = (SELECT RaceID FROM params)
AND CommanderType = 1
AND Deceased = 0
AND RetireStatus = 0
AND (SELECT NewRankID FROM promotions WHERE CommanderID = FCT_Commander.CommanderID) IS NOT NULL;

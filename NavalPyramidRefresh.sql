WITH
params AS (
  SELECT
    141 AS GameID,
    792 AS RaceID
),

-- Rank IDs
rank_ids AS (
  SELECT
    MAX(CASE WHEN RankName = 'First Space Lord' THEN RankID END) AS Rank_FSL,
    MAX(CASE WHEN RankName = 'Admiral'          THEN RankID END) AS Rank_ADM,
    MAX(CASE WHEN RankName = 'Vice Admiral'     THEN RankID END) AS Rank_VADM,
    MAX(CASE WHEN RankName = 'Rear Admiral'     THEN RankID END) AS Rank_RADM,
    MAX(CASE WHEN RankName = 'Commodore'        THEN RankID END) AS Rank_CDRR,
    MAX(CASE WHEN RankName = 'Captain'          THEN RankID END) AS Rank_CAPT,
    MAX(CASE WHEN RankName = 'Commander'        THEN RankID END) AS Rank_CDR
  FROM FCT_Ranks r
  JOIN params p
  WHERE r.GameID = p.GameID
    AND r.RaceID = p.RaceID
),

-- Bonus IDs
bonus_ids AS (
  SELECT
    MAX(CASE WHEN Description = 'Reaction'      THEN BonusID END) AS Bonus_Reaction,
    MAX(CASE WHEN Description = 'Tactical'      THEN BonusID END) AS Bonus_Tactical,
    MAX(CASE WHEN Description = 'Crew Training' THEN BonusID END) AS Bonus_CrewTraining
  FROM DIM_CommanderBonusType
),

-- Score officers
scores AS (
  SELECT
    c.CommanderID,

    COALESCE(MAX(CASE WHEN b.BonusID = (SELECT Bonus_Reaction FROM bonus_ids) THEN b.BonusValue END), 1.00) AS Reaction,
    COALESCE(MAX(CASE WHEN b.BonusID = (SELECT Bonus_Tactical FROM bonus_ids) THEN b.BonusValue END), 1.00) AS Tactical,
    COALESCE(MAX(CASE WHEN b.BonusID = (SELECT Bonus_CrewTraining FROM bonus_ids) THEN b.BonusValue END), 1.00) AS CrewTraining,

    COALESCE(SUM(b.BonusValue), 0) AS TotalScore,

    ( 3.0 * COALESCE(MAX(CASE WHEN b.BonusID = (SELECT Bonus_Reaction FROM bonus_ids) THEN b.BonusValue END), 1.00)
    + 2.0 * COALESCE(MAX(CASE WHEN b.BonusID = (SELECT Bonus_Tactical FROM bonus_ids) THEN b.BonusValue END), 1.00)
    + 1.0 * COALESCE(MAX(CASE WHEN b.BonusID = (SELECT Bonus_CrewTraining FROM bonus_ids) THEN b.BonusValue END), 1.00)
    ) AS UsefulScore

  FROM FCT_Commander c
  JOIN params p
  LEFT JOIN FCT_CommanderBonuses b
    ON b.GameID = c.GameID
   AND b.CommanderID = c.CommanderID

  WHERE
    c.GameID = p.GameID
    AND c.RaceID = p.RaceID
    AND c.CommanderType = 0
    AND c.Deceased = 0
    AND c.RetireStatus = 0

  GROUP BY c.CommanderID
),

-- Eligible population size for dynamic bucket scaling
totals AS (
  SELECT COUNT(*) AS CommanderCount
  FROM scores
),

-- Dynamic cumulative boundaries using the original 255-shape pyramid
bounds AS (
  SELECT
    CommanderCount,
    (CommanderCount * 2   + 254) / 255 AS b_fsl,
    (CommanderCount * 6   + 254) / 255 AS b_adm,
    (CommanderCount * 14  + 254) / 255 AS b_vadm,
    (CommanderCount * 30  + 254) / 255 AS b_radm,
    (CommanderCount * 62  + 254) / 255 AS b_cdrr,
    (CommanderCount * 126 + 254) / 255 AS b_capt,
    CommanderCount AS b_cdr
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

-- 255 pyramid
promotions AS (
  SELECT
    r.CommanderID,
    CASE
      WHEN r.rn <= bd.b_fsl  THEN (SELECT Rank_FSL  FROM rank_ids)
      WHEN r.rn <= bd.b_adm  THEN (SELECT Rank_ADM  FROM rank_ids)
      WHEN r.rn <= bd.b_vadm THEN (SELECT Rank_VADM FROM rank_ids)
      WHEN r.rn <= bd.b_radm THEN (SELECT Rank_RADM FROM rank_ids)
      WHEN r.rn <= bd.b_cdrr THEN (SELECT Rank_CDRR FROM rank_ids)
      WHEN r.rn <= bd.b_capt THEN (SELECT Rank_CAPT FROM rank_ids)
      WHEN r.rn <= bd.b_cdr  THEN (SELECT Rank_CDR  FROM rank_ids)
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
AND CommanderType = 0
AND Deceased = 0
AND RetireStatus = 0
AND (SELECT NewRankID FROM promotions WHERE CommanderID = FCT_Commander.CommanderID) IS NOT NULL;

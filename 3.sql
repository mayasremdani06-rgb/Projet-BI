/* =====================================================================
   WAN_DW : entrepôt en étoile du projet BI04 (analyse trafic / bande passante)
   Logique identique au TP3/TP5 : dimensions d'abord, faits en dernier.
   2 tables de faits : Fait_Trafic (OLTP)  et  Fait_Prestataire (CSV)
   Dimensions conformes : Dim_Date et Dim_Liaison (partagées par les 2 faits)
   ATTENTION : ce script SUPPRIME la base WAN_DW si elle existe.
   NB : script non exécuté ici - à tester dans SSMS. Les colonnes de
        ods_RelevePrestataire sont supposées (voir section 3).
   ===================================================================== */
USE master;
GO
IF DB_ID('WAN_DW') IS NOT NULL
BEGIN
    ALTER DATABASE WAN_DW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE WAN_DW;
END
GO
CREATE DATABASE WAN_DW;
GO
USE WAN_DW;
GO

/* ---------- 1. DIMENSIONS ---------- */
CREATE TABLE dbo.Dim_Date (
    DateKey       INT          NOT NULL PRIMARY KEY,      -- AAAAMMJJ
    DateComplete  DATE         NOT NULL,
    Jour          TINYINT      NOT NULL,
    NumMois       TINYINT      NOT NULL,
    NomMois       NVARCHAR(10) NOT NULL,
    Trimestre     TINYINT      NOT NULL,
    Annee         SMALLINT     NOT NULL,
    MoisKey       INT          NOT NULL                   -- AAAAMM (tri des mois)
);

CREATE TABLE dbo.Dim_Liaison (                            -- DIMENSION CONFORME
    LiaisonKey      INT IDENTITY(1,1) PRIMARY KEY,
    LiaisonID       INT          NOT NULL UNIQUE,         -- clé métier OLTP
    CodeLiaison     VARCHAR(10)  NOT NULL UNIQUE,         -- LNK-001 ... (clé de rapprochement CSV)
    Capacite_Mbps   INT          NULL,
    Operateur       NVARCHAR(50) NULL,
    NomSiteSource   NVARCHAR(100) NULL,
    TypeSiteSource  NVARCHAR(25) NULL,
    NomSiteCible    NVARCHAR(100) NULL,
    IDCommune       INT          NULL,
    NomCommune      NVARCHAR(80) NULL,
    IDWilaya        INT          NULL,
    NomWilaya       NVARCHAR(50) NULL,
    IDRegion        INT          NULL,
    NomRegion       NVARCHAR(30) NULL
);

CREATE TABLE dbo.Dim_Interface (
    InterfaceKey    INT IDENTITY(1,1) PRIMARY KEY,
    InterfaceID     INT          NOT NULL UNIQUE,
    BandePassante   INT          NULL,
    RouterID        INT          NULL,
    NomSiteRouteur  NVARCHAR(100) NULL
);

/* ---------- 2. FAITS ---------- */
CREATE TABLE dbo.Fait_Trafic (                            -- grain : 1 relevé de trafic (ReleveID) d'une interface
    ReleveID          BIGINT        NOT NULL PRIMARY KEY, -- dimension dégénérée
    DateKey           INT           NOT NULL REFERENCES dbo.Dim_Date(DateKey),
    LiaisonKey        INT           NOT NULL REFERENCES dbo.Dim_Liaison(LiaisonKey),
    InterfaceKey      INT           NOT NULL REFERENCES dbo.Dim_Interface(InterfaceKey),
    DateHeureReleve   DATETIME2(0)  NOT NULL,
    DebitEntrant_Mbps DECIMAL(12,3) NULL,
    DebitSortant_Mbps DECIMAL(12,3) NULL,
    OctetsEntrants    BIGINT        NULL,
    OctetsSortants    BIGINT        NULL,
    TauxErreur_Pct    DECIMAL(8,3)  NULL                  -- non additive : AVG/MAX
);

CREATE TABLE dbo.Fait_Prestataire (                       -- grain : 1 relevé prestataire par liaison et par jour
    LiaisonKey        INT           NOT NULL REFERENCES dbo.Dim_Liaison(LiaisonKey),
    DateKey           INT           NOT NULL REFERENCES dbo.Dim_Date(DateKey),
    RefReleveExterne  NVARCHAR(50)  NOT NULL,             -- ex. PRE-001 (traçabilité)
    Prestataire       NVARCHAR(100) NULL,
    Capacite_Mbps     INT           NULL,
    Occupation_Pct    DECIMAL(5,2)  NULL,                 -- non additive : AVG/MAX
    Perte_Pct         DECIMAL(5,2)  NULL,                 -- non additive : AVG/MAX
    CONSTRAINT PK_Fait_Prestataire PRIMARY KEY (LiaisonKey, DateKey)   -- évite le double comptage
);
GO

/* =====================================================================
   3. REQUÊTES SOURCE (à coller dans les Sources OLE DB du package SSIS,
      connexion CM_ODS = WAN_ODS) - exactement la logique du TP5
   ===================================================================== */

/* --- 3.1 Vider le DW (tâche SQL, connexion CM_DW) : faits d'abord ---
DELETE FROM Fait_Prestataire;
DELETE FROM Fait_Trafic;
DELETE FROM Dim_Interface;
DELETE FROM Dim_Liaison;
DELETE FROM Dim_Date;
*/

/* --- 3.2 Dim_Date : calendrier complet (annexe TP5), bornes prises sur l'ODS --- */
/*
WITH Bornes AS (
    SELECT DATEFROMPARTS(YEAR(MIN(DateHeureReleve)), 1, 1)  AS Debut,
           DATEFROMPARTS(YEAR(MAX(DateHeureReleve)), 12, 31) AS Fin
    FROM dbo.ods_ReleveTrafic
),
Cal AS (
    SELECT Debut AS D, Fin FROM Bornes
    UNION ALL
    SELECT DATEADD(DAY, 1, D), Fin FROM Cal WHERE D < Fin
)
SELECT D AS DateComplete,
       YEAR(D)*10000 + MONTH(D)*100 + DAY(D)      AS DateKey,
       CAST(DAY(D) AS TINYINT)                    AS Jour,
       CAST(MONTH(D) AS TINYINT)                  AS NumMois,
       CHOOSE(MONTH(D), N'Janvier',N'Février',N'Mars',N'Avril',N'Mai',N'Juin',
              N'Juillet',N'Août',N'Septembre',N'Octobre',N'Novembre',N'Décembre') AS NomMois,
       CAST((MONTH(D)+2)/3 AS TINYINT)            AS Trimestre,
       CAST(YEAR(D) AS SMALLINT)                  AS Annee,
       YEAR(D)*100 + MONTH(D)                     AS MoisKey
FROM Cal
OPTION (MAXRECURSION 0);
*/

/* --- 3.3 Dim_Liaison : jointure site source / commune / wilaya / région --- */
/*
SELECT L.LiaisonID,
       'LNK-' + RIGHT('000' + CAST(L.LiaisonID AS VARCHAR(3)), 3) AS CodeLiaison,  -- règle de rapprochement : A VERIFIER
       L.Capacite_Mbps, L.Operateur,
       SS.NomSite  AS NomSiteSource, SS.TypeSite AS TypeSiteSource,
       SC.NomSite  AS NomSiteCible,
       C.IDCommune, C.NomCommune, W.IDWilaya, W.NomWilaya, R.IDRegion, R.NomRegion
FROM ods_LiaisonWAN L
JOIN ods_Site    SS ON SS.SiteID    = L.SiteSourceID
LEFT JOIN ods_Site SC ON SC.SiteID  = L.SiteCibleID
JOIN ods_Commune C  ON C.IDCommune  = SS.IDCommune
JOIN ods_Wilaya  W  ON W.IDWilaya   = C.IDWilaya
JOIN ods_Region  R  ON R.IDRegion   = W.IDRegion;
*/

/* --- 3.4 Dim_Interface --- */
/*
SELECT I.InterfaceID, I.BandePassante, I.RouterID, S.NomSite AS NomSiteRouteur
FROM ods_InterfaceReseau I
JOIN ods_Routeur RT ON RT.RouterID = I.RouterID
JOIN ods_Site    S  ON S.SiteID    = RT.SiteID;
*/

/* --- 3.5 Fait_Trafic : source (puis 2 Recherches CM_DW : LiaisonID->LiaisonKey, InterfaceID->InterfaceKey) --- */
/*
SELECT T.ReleveID,
       CONVERT(INT, CONVERT(CHAR(8), T.DateHeureReleve, 112)) AS DateKey,
       T.DateHeureReleve, T.DebitEntrant_Mbps, T.DebitSortant_Mbps,
       T.OctetsEntrants, T.OctetsSortants, T.TauxErreur_Pct,
       T.InterfaceID, I.LiaisonID
FROM ods_ReleveTrafic T
JOIN ods_InterfaceReseau I ON I.InterfaceID = T.InterfaceID;
*/

/* --- 3.6 Fait_Prestataire : source (puis 1 Recherche CM_DW : LiaisonID->LiaisonKey)
        ADAPTER les noms de colonnes de ods_RelevePrestataire a ton DDL --- */
/*
SELECT P.RefReleveExterne, P.Prestataire, P.Capacite_Mbps, P.Occupation_Pct, P.Perte_Pct,
       CONVERT(INT, CONVERT(CHAR(8), P.DateReleve, 112)) AS DateKey,
       L.LiaisonID
FROM ods_RelevePrestataire P
JOIN ods_LiaisonWAN L
  ON 'LNK-' + RIGHT('000' + CAST(L.LiaisonID AS VARCHAR(3)), 3) = P.CodeLiaison;
*/

/* Requêtes des composants Recherche (connexion CM_DW) :
   Liaison   : SELECT LiaisonKey,   LiaisonID   FROM Dim_Liaison
   Interface : SELECT InterfaceKey, InterfaceID FROM Dim_Interface
   Comportement sans correspondance : "Faire échouer le composant" (comme TP5)
*/

/* =====================================================================
   4. CONTRÔLES DE FIN DE CHARGEMENT (à lancer dans WAN_DW)
   ===================================================================== */
/*
SELECT (SELECT COUNT(*) FROM WAN_ODS.dbo.ods_ReleveTrafic)     AS TraficODS,
       (SELECT COUNT(*) FROM Fait_Trafic)                      AS TraficDW,
       (SELECT COUNT(*) FROM WAN_ODS.dbo.ods_RelevePrestataire) AS PrestaODS,
       (SELECT COUNT(*) FROM Fait_Prestataire)                 AS PrestaDW;
-- Les deux paires doivent être égales.
*/
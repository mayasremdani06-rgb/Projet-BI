/* =============================================================================
   WAN_ODS : zone de préparation du projet fil rouge BI 04 (Analyse WAN)
   -----------------------------------------------------------------------------
   Mis à jour le 22/12/2026 d'après la structure réelle de la base (14 tables).
   Alignée sur WAN_OLTP (8 tables) et releves_prestataire_liaisons.csv.
   Contient :
     - stg_Releves_Prestataire : copie brute du CSV prestataire (tout en texte)
     - ods_* : tables nettoyées, typées et cohérentes avec les référentiels
     - ods_Rejet_Trafic      : relevés de trafic aberrants mis de côté, avec
                               motif (35 lignes observées)
     - ods_Rejet_Prestataire : lignes prestataire isolées pour audit
                               (4 lignes observées ; colonnes brutes en texte)
     - ods_Rejet             : doublons ou lignes rejetées avec motif et source
                               (2 lignes observées)
     - etl_Journal_Execution : traçabilité de chaque exécution ETL / SSIS
   Réexécutable : supprime la base si elle existe déjà. ATTENTION : cela efface
   les données chargées par les packages 01 et 02 ; il faut ensuite les rejouer.
   ============================================================================= */

USE master;
GO
IF DB_ID('WAN_ODS') IS NOT NULL
BEGIN
    ALTER DATABASE WAN_ODS SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE WAN_ODS;
END
GO
CREATE DATABASE WAN_ODS;
GO
USE WAN_ODS;
GO

/* ---------------------------------------------------------------------------
   1. STAGING : copie brute du CSV prestataire (aucune perte à la lecture)
   --------------------------------------------------------------------------- */
CREATE TABLE stg_Releves_Prestataire (
    IDLigne            INT IDENTITY(1,1) NOT NULL,
    Ref_Releve_Externe NVARCHAR(50)      NULL,
    Code_Liaison       NVARCHAR(50)      NULL,
    Date_Releve        NVARCHAR(50)      NULL,
    Prestataire        NVARCHAR(100)     NULL,
    Capacite_Mbps      NVARCHAR(50)      NULL,
    Occupation_Pct     NVARCHAR(50)      NULL,
    Perte_Pct          NVARCHAR(50)      NULL,
    Statut_Releve      NVARCHAR(50)      NULL,
    NomFichier         NVARCHAR(260)     NOT NULL,
    DateChargement     DATETIME2(0)      NOT NULL CONSTRAINT DF_stgPrest_Date DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_stg_Releves_Prestataire PRIMARY KEY (IDLigne)
);

/* ---------------------------------------------------------------------------
   2. ODS : référentiels et relevés internes (issus de WAN_OLTP)
   --------------------------------------------------------------------------- */
CREATE TABLE ods_Region (
    IDRegion  INT          NOT NULL,
    NomRegion NVARCHAR(30) NOT NULL,
    CONSTRAINT PK_ods_Region PRIMARY KEY (IDRegion)
);

CREATE TABLE ods_Wilaya (
    IDWilaya  INT          NOT NULL,
    NomWilaya NVARCHAR(50) NOT NULL,
    IDRegion  INT          NOT NULL,
    CONSTRAINT PK_ods_Wilaya        PRIMARY KEY (IDWilaya),
    CONSTRAINT FK_ods_Wilaya_Region FOREIGN KEY (IDRegion) REFERENCES ods_Region(IDRegion)
);

CREATE TABLE ods_Commune (
    IDCommune  INT          NOT NULL,
    NomCommune NVARCHAR(80) NOT NULL,
    IDWilaya   INT          NOT NULL,
    CONSTRAINT PK_ods_Commune        PRIMARY KEY (IDCommune),
    CONSTRAINT FK_ods_Commune_Wilaya FOREIGN KEY (IDWilaya) REFERENCES ods_Wilaya(IDWilaya)
);

CREATE TABLE ods_Site (
    SiteID    INT           NOT NULL,
    CodeSite  VARCHAR(15)   NOT NULL,
    NomSite   NVARCHAR(100) NOT NULL,
    TypeSite  NVARCHAR(25)  NOT NULL,
    IDCommune INT           NOT NULL,
    CONSTRAINT PK_ods_Site         PRIMARY KEY (SiteID),
    CONSTRAINT FK_ods_Site_Commune FOREIGN KEY (IDCommune) REFERENCES ods_Commune(IDCommune)
);

CREATE TABLE ods_Routeur (
    RouterID     INT         NOT NULL,
    HostName     VARCHAR(50) NOT NULL,
    IPManagement VARCHAR(15) NOT NULL,
    Modele       VARCHAR(40) NOT NULL,
    SiteID       INT         NOT NULL,
    CONSTRAINT PK_ods_Routeur      PRIMARY KEY (RouterID),
    CONSTRAINT FK_ods_Routeur_Site FOREIGN KEY (SiteID) REFERENCES ods_Site(SiteID)
);

CREATE TABLE ods_LiaisonWAN (
    LiaisonID     INT          NOT NULL,
    CodeLiaison   VARCHAR(10)  NOT NULL,
    TypeLiaison   VARCHAR(20)  NOT NULL,
    Capacite_Mbps INT          NOT NULL,
    Operateur     NVARCHAR(50) NOT NULL,
    SiteSourceID  INT          NOT NULL,
    SiteCibleID   INT          NOT NULL,
    CONSTRAINT PK_ods_LiaisonWAN   PRIMARY KEY (LiaisonID),
    CONSTRAINT UQ_ods_Liaison_Code UNIQUE (CodeLiaison),
    CONSTRAINT FK_ods_Liaison_Src  FOREIGN KEY (SiteSourceID) REFERENCES ods_Site(SiteID),
    CONSTRAINT FK_ods_Liaison_Dst  FOREIGN KEY (SiteCibleID)  REFERENCES ods_Site(SiteID)
);

CREATE TABLE ods_InterfaceReseau (
    InterfaceID   INT         NOT NULL,
    NomInterface  VARCHAR(30) NOT NULL,
    BandePassante INT         NOT NULL,
    StatutAdmin   VARCHAR(10) NOT NULL,
    RouterID      INT         NOT NULL,
    LiaisonID     INT         NOT NULL,
    CONSTRAINT PK_ods_Interface     PRIMARY KEY (InterfaceID),
    CONSTRAINT FK_ods_Interface_Rtr FOREIGN KEY (RouterID)  REFERENCES ods_Routeur(RouterID),
    CONSTRAINT FK_ods_Interface_Lnk FOREIGN KEY (LiaisonID) REFERENCES ods_LiaisonWAN(LiaisonID)
);

CREATE TABLE ods_ReleveTrafic (
    ReleveID          BIGINT        NOT NULL,
    DateHeureReleve   DATETIME2(0)  NOT NULL,
    DebitEntrant_Mbps DECIMAL(10,2) NOT NULL,
    DebitSortant_Mbps DECIMAL(10,2) NOT NULL,
    OctetsEntrants    BIGINT        NOT NULL,
    OctetsSortants    BIGINT        NOT NULL,
    TauxErreur_Pct    DECIMAL(5,2)  NOT NULL,
    InterfaceID       INT           NOT NULL,
    CONSTRAINT PK_ods_ReleveTrafic PRIMARY KEY (ReleveID),
    CONSTRAINT CK_ods_Releve_Deb   CHECK (DebitEntrant_Mbps >= 0 AND DebitSortant_Mbps >= 0),
    CONSTRAINT CK_ods_Releve_Oct   CHECK (OctetsEntrants >= 0 AND OctetsSortants >= 0),
    CONSTRAINT CK_ods_Releve_Err   CHECK (TauxErreur_Pct BETWEEN 0 AND 100),
    CONSTRAINT FK_ods_Releve_Intf  FOREIGN KEY (InterfaceID) REFERENCES ods_InterfaceReseau(InterfaceID)
);

/* ---------------------------------------------------------------------------
   3. ODS : relevés prestataire nettoyés et harmonisés
   --------------------------------------------------------------------------- */
CREATE TABLE ods_RelevePrestataire (
    RefReleveExterne VARCHAR(25)   NOT NULL,
    CodeLiaison      VARCHAR(10)   NOT NULL,
    DateReleve       DATE          NOT NULL,
    Prestataire      NVARCHAR(80)  NOT NULL,
    Capacite_Mbps    INT           NOT NULL,
    Occupation_Pct   DECIMAL(5,2)  NOT NULL,
    Perte_Pct        DECIMAL(5,2)  NOT NULL,
    StatutReleve     NVARCHAR(20)  NOT NULL,
    NomFichier       NVARCHAR(260) NOT NULL,
    DateChargement   DATETIME2(0)  NOT NULL CONSTRAINT DF_odsPrest_Date DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_RelevePrestataire PRIMARY KEY (CodeLiaison, DateReleve, RefReleveExterne),
    CONSTRAINT CK_ods_Prest_Cap         CHECK (Capacite_Mbps > 0),
    CONSTRAINT CK_ods_Prest_Occ         CHECK (Occupation_Pct BETWEEN 0 AND 100),
    CONSTRAINT CK_ods_Prest_Perte       CHECK (Perte_Pct BETWEEN 0 AND 100),
    CONSTRAINT FK_ods_Prest_Liaison     FOREIGN KEY (CodeLiaison) REFERENCES ods_LiaisonWAN(CodeLiaison)
);

/* ---------------------------------------------------------------------------
   4. REJETS, QUARANTAINES ET JOURNALISATION ETL
   --------------------------------------------------------------------------- */

-- Relevés de trafic aberrants (débit > bande passante, taux d'erreur aberrant,
-- relevé à zéro). Mêmes colonnes que ods_ReleveTrafic + Motif.
-- Pas de clé primaire : non vérifiée sur la base réelle (un relevé pourrait
-- théoriquement être écarté pour plusieurs motifs).
CREATE TABLE ods_Rejet_Trafic (
    ReleveID          BIGINT        NOT NULL,
    DateHeureReleve   DATETIME2(0)  NOT NULL,
    DebitEntrant_Mbps DECIMAL(10,2) NOT NULL,
    DebitSortant_Mbps DECIMAL(10,2) NOT NULL,
    OctetsEntrants    BIGINT        NOT NULL,
    OctetsSortants    BIGINT        NOT NULL,
    TauxErreur_Pct    DECIMAL(5,2)  NOT NULL,
    InterfaceID       INT           NOT NULL,
    Motif             NVARCHAR(60)  NOT NULL,
    DateQuarantaine   DATETIME2(0)  NOT NULL CONSTRAINT DF_odsRejTrafic_Date DEFAULT (SYSDATETIME())
);

-- Lignes prestataire isolées (référence inconnue, perte manquante ou négative).
-- Les noms de colonnes (IDQuarantaine, MotifQuarantaine, DateQuarantaine) sont
-- ceux de la base réelle, hérités d'un ancien nom de table.
CREATE TABLE ods_Rejet_Prestataire (
    IDQuarantaine      INT IDENTITY(1,1) NOT NULL,
    Ref_Releve_Externe NVARCHAR(50)      NULL,
    Code_Liaison       NVARCHAR(50)      NULL,
    Date_Releve_Brute  NVARCHAR(50)      NULL,
    Capacite_Brute     NVARCHAR(50)      NULL,
    Occupation_Brute   NVARCHAR(50)      NULL,
    Perte_Brute        NVARCHAR(50)      NULL,
    MotifQuarantaine   NVARCHAR(150)     NOT NULL,
    NomFichier         NVARCHAR(260)     NOT NULL,
    DateQuarantaine    DATETIME2(0)      NOT NULL CONSTRAINT DF_odsRejPrest_Date DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_ods_Rejet_Prestataire PRIMARY KEY (IDQuarantaine)
);

-- Doublons ou lignes rejetées, avec motif et source.
CREATE TABLE ods_Rejet (
    IDRejet    INT IDENTITY(1,1) NOT NULL,
    NomFichier NVARCHAR(260)     NOT NULL,
    RefExterne NVARCHAR(50)      NULL,
    LigneBrute NVARCHAR(500)     NULL,
    MotifRejet NVARCHAR(150)     NOT NULL,
    DateRejet  DATETIME2(0)      NOT NULL CONSTRAINT DF_odsRejet_Date DEFAULT (SYSDATETIME()),
    Source     VARCHAR(50)       NULL,
    CONSTRAINT PK_ods_Rejet PRIMARY KEY (IDRejet)
);

CREATE TABLE etl_Journal_Execution (
    IDExecution       INT IDENTITY(1,1) NOT NULL,
    NomPackage        NVARCHAR(100)     NOT NULL,
    DateDebut         DATETIME2(0)      NOT NULL,
    DateFin           DATETIME2(0)      NOT NULL CONSTRAINT DF_etlJrn_Fin DEFAULT (SYSDATETIME()),
    StatutExecution   VARCHAR(20)       NOT NULL,
    LignesLues        INT               NOT NULL CONSTRAINT DF_etlJrn_Lus DEFAULT (0),
    LignesChargees    INT               NOT NULL CONSTRAINT DF_etlJrn_Chg DEFAULT (0),
    LignesQuarantaine INT               NOT NULL CONSTRAINT DF_etlJrn_Qua DEFAULT (0),
    LignesRejetees    INT               NOT NULL CONSTRAINT DF_etlJrn_Rej DEFAULT (0),
    Commentaire       NVARCHAR(300)     NULL,
    CONSTRAINT PK_etl_Journal_Execution PRIMARY KEY (IDExecution)
);
GO

PRINT 'Base WAN_ODS créée : 14 tables (staging, ODS, rejets, journal ETL).';
GO

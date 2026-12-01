/* =============================================================================
   WAN_DW : Data Warehouse (schéma en constellation) du projet BI 04
   -----------------------------------------------------------------------------
   Deux tables de faits :
     - Fact_TraficInterface  : granularité = 1 relevé horodaté / interface (OLTP)
     - Fact_RelevePrestataire: granularité = 1 relevé prestataire / liaison / date
   Dimensions conformes (partagées par les 2 faits) :
     - Dim_Date    : clé intelligente AAAAMMJJ + MoisKey AAAAMM
     - Dim_Liaison : clé de substitution LiaisonKey + BK CodeLiaison (LNK-001..060)
                     + hiérarchie géographique dénormalisée
   Dimensions spécifiques :
     - Dim_Interface   : rattachée à Fact_TraficInterface
     - Dim_Prestataire : rattachée à Fact_RelevePrestataire
   Réexécutable : supprime la base si elle existe déjà.
   ============================================================================= */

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

/* ---------------------------------------------------------------------------
   1. DIMENSIONS CONFORMES
   --------------------------------------------------------------------------- */
CREATE TABLE Dim_Date (
    DateKey      INT          NOT NULL, -- AAAAMMJJ
    DateComplete DATE         NOT NULL,
    Jour         TINYINT      NOT NULL,
    NumMois      TINYINT      NOT NULL,
    NomMois      NVARCHAR(20) NOT NULL,
    Trimestre    TINYINT      NOT NULL,
    Annee        SMALLINT     NOT NULL,
    MoisKey      INT          NOT NULL, -- AAAAMM
    CONSTRAINT PK_Dim_Date          PRIMARY KEY (DateKey),
    CONSTRAINT UQ_Dim_Date_Complete UNIQUE (DateComplete)
);

CREATE TABLE Dim_Liaison (
    LiaisonKey            INT IDENTITY(1,1) NOT NULL,
    CodeLiaison           VARCHAR(10)       NOT NULL, -- BK : LNK-001..LNK-060
    TypeLiaison           VARCHAR(20)       NOT NULL,
    CapaciteNominale_Mbps INT               NOT NULL,
    CodeSiteSource        VARCHAR(15)       NOT NULL,
    NomSiteSource         NVARCHAR(100)     NOT NULL,
    TypeSiteSource        NVARCHAR(25)      NOT NULL,
    NomCommune            NVARCHAR(80)      NOT NULL,
    IDWilaya              INT               NOT NULL,
    NomWilaya             NVARCHAR(50)      NOT NULL,
    IDRegion              INT               NOT NULL,
    NomRegion             NVARCHAR(30)      NOT NULL,
    CONSTRAINT PK_Dim_Liaison      PRIMARY KEY (LiaisonKey),
    CONSTRAINT UQ_Dim_Liaison_Code UNIQUE (CodeLiaison)
);

/* ---------------------------------------------------------------------------
   2. DIMENSIONS SPÉCIFIQUES
   --------------------------------------------------------------------------- */
CREATE TABLE Dim_Interface (
    InterfaceKey    INT IDENTITY(1,1) NOT NULL,
    InterfaceID     INT               NOT NULL, -- BK
    NomInterface    VARCHAR(30)       NOT NULL,
    HostNameRouteur VARCHAR(50)       NOT NULL,
    ModeleRouteur   VARCHAR(40)       NOT NULL,
    BandePassante   INT               NOT NULL,
    CONSTRAINT PK_Dim_Interface    PRIMARY KEY (InterfaceKey),
    CONSTRAINT UQ_Dim_Interface_BK UNIQUE (InterfaceID)
);

CREATE TABLE Dim_Prestataire (
    PrestataireKey INT IDENTITY(1,1) NOT NULL,
    NomPrestataire NVARCHAR(80)      NOT NULL,
    StatutReleve   NVARCHAR(20)      NOT NULL,
    CONSTRAINT PK_Dim_Prestataire PRIMARY KEY (PrestataireKey),
    CONSTRAINT UQ_Dim_Prestataire UNIQUE (NomPrestataire, StatutReleve)
);

/* ---------------------------------------------------------------------------
   3. TABLES DE FAITS
   --------------------------------------------------------------------------- */
CREATE TABLE Fact_TraficInterface (
    ReleveID          BIGINT        NOT NULL, -- Dimension dégénérée
    DateKey           INT           NOT NULL,
    LiaisonKey        INT           NOT NULL,
    InterfaceKey      INT           NOT NULL,
    HeureReleve       TINYINT       NOT NULL,
    DebitEntrant_Mbps DECIMAL(10,2) NOT NULL,
    DebitSortant_Mbps DECIMAL(10,2) NOT NULL,
    OctetsEntrants    BIGINT        NOT NULL,
    OctetsSortants    BIGINT        NOT NULL,
    TauxErreur_Pct    DECIMAL(5,2)  NOT NULL,
    CONSTRAINT PK_Fact_TraficInterface PRIMARY KEY (ReleveID),
    CONSTRAINT FK_FactTrafic_Date      FOREIGN KEY (DateKey)      REFERENCES Dim_Date(DateKey),
    CONSTRAINT FK_FactTrafic_Liaison   FOREIGN KEY (LiaisonKey)   REFERENCES Dim_Liaison(LiaisonKey),
    CONSTRAINT FK_FactTrafic_Interface FOREIGN KEY (InterfaceKey) REFERENCES Dim_Interface(InterfaceKey)
);

CREATE TABLE Fact_RelevePrestataire (
    RelevePrestataireKey INT IDENTITY(1,1) NOT NULL,
    RefReleveExterne     VARCHAR(25)       NOT NULL, -- Dimension dégénérée
    DateKey              INT               NOT NULL,
    LiaisonKey           INT               NOT NULL,
    PrestataireKey       INT               NOT NULL,
    Capacite_Mbps        INT               NOT NULL,
    Occupation_Pct       DECIMAL(5,2)      NOT NULL,
    Perte_Pct            DECIMAL(5,2)      NOT NULL,
    CONSTRAINT PK_Fact_RelevePrestataire PRIMARY KEY (RelevePrestataireKey),
    CONSTRAINT UQ_Fact_Prestataire_Grain UNIQUE (LiaisonKey, DateKey, RefReleveExterne),
    CONSTRAINT FK_FactPrest_Date         FOREIGN KEY (DateKey)        REFERENCES Dim_Date(DateKey),
    CONSTRAINT FK_FactPrest_Liaison      FOREIGN KEY (LiaisonKey)     REFERENCES Dim_Liaison(LiaisonKey),
    CONSTRAINT FK_FactPrest_Prestataire  FOREIGN KEY (PrestataireKey) REFERENCES Dim_Prestataire(PrestataireKey)
);

CREATE INDEX IX_FactTrafic_Date    ON Fact_TraficInterface (DateKey);
CREATE INDEX IX_FactTrafic_Liaison ON Fact_TraficInterface (LiaisonKey);
CREATE INDEX IX_FactPrest_Date     ON Fact_RelevePrestataire (DateKey);
CREATE INDEX IX_FactPrest_Liaison  ON Fact_RelevePrestataire (LiaisonKey);
GO

PRINT 'Base WAN_DW créée : 4 dimensions et 2 tables de faits prêtes.';
GO
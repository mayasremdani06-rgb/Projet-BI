USE master;
GO
IF DB_ID('WAN_OLTP') IS NOT NULL
BEGIN
    ALTER DATABASE WAN_OLTP SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE WAN_OLTP;
END
GO
CREATE DATABASE WAN_OLTP;
GO
USE WAN_OLTP;
GO

CREATE TABLE Region (
    IDRegion  INT          NOT NULL,
    NomRegion NVARCHAR(30) NOT NULL,
    CONSTRAINT PK_Region     PRIMARY KEY (IDRegion),
    CONSTRAINT UQ_Region_Nom UNIQUE (NomRegion)
);

CREATE TABLE Wilaya (
    IDWilaya  INT          NOT NULL,
    NomWilaya NVARCHAR(50) NOT NULL,
    IDRegion  INT          NOT NULL,
    CONSTRAINT PK_Wilaya        PRIMARY KEY (IDWilaya),
    CONSTRAINT CK_Wilaya_Code   CHECK (IDWilaya BETWEEN 1 AND 58),
    CONSTRAINT FK_Wilaya_Region FOREIGN KEY (IDRegion) REFERENCES Region(IDRegion)
);

CREATE TABLE Commune (
    IDCommune  INT          NOT NULL,
    NomCommune NVARCHAR(80) NOT NULL,
    IDWilaya   INT          NOT NULL,
    CONSTRAINT PK_Commune        PRIMARY KEY (IDCommune),
    CONSTRAINT FK_Commune_Wilaya FOREIGN KEY (IDWilaya) REFERENCES Wilaya(IDWilaya)
);

CREATE TABLE Site (
    SiteID    INT           NOT NULL,
    CodeSite  VARCHAR(15)   NOT NULL,
    NomSite   NVARCHAR(100) NOT NULL,
    TypeSite  NVARCHAR(25)  NOT NULL,
    IDCommune INT           NOT NULL,
    CONSTRAINT PK_Site         PRIMARY KEY (SiteID),
    CONSTRAINT UQ_Site_Code    UNIQUE (CodeSite),
    CONSTRAINT CK_Site_Type    CHECK (TypeSite IN (N'Data Center', N'Siège', N'Agence régionale', N'Agence', N'Petite agence')),
    CONSTRAINT FK_Site_Commune FOREIGN KEY (IDCommune) REFERENCES Commune(IDCommune)
);

CREATE TABLE Routeur (
    RouterID     INT         NOT NULL,
    HostName     VARCHAR(50) NOT NULL,
    IPManagement VARCHAR(15) NOT NULL,
    Modele       VARCHAR(40) NOT NULL,
    SiteID       INT         NOT NULL,
    CONSTRAINT PK_Routeur      PRIMARY KEY (RouterID),
    CONSTRAINT UQ_Routeur_Host UNIQUE (HostName),
    CONSTRAINT UQ_Routeur_IP   UNIQUE (IPManagement),
    CONSTRAINT FK_Routeur_Site FOREIGN KEY (SiteID) REFERENCES Site(SiteID)
);

CREATE TABLE LiaisonWAN (
    LiaisonID     INT          NOT NULL,
    CodeLiaison   VARCHAR(10)  NOT NULL,
    TypeLiaison   VARCHAR(20)  NOT NULL,
    Capacite_Mbps INT          NOT NULL,
    Operateur     NVARCHAR(50) NOT NULL,
    SiteSourceID  INT          NOT NULL,
    SiteCibleID   INT          NOT NULL,
    CONSTRAINT PK_LiaisonWAN    PRIMARY KEY (LiaisonID),
    CONSTRAINT UQ_Liaison_Code  UNIQUE (CodeLiaison),
    CONSTRAINT CK_Liaison_Code  CHECK (CodeLiaison LIKE 'LNK-[0-9][0-9][0-9]'),
    CONSTRAINT CK_Liaison_Type  CHECK (TypeLiaison IN ('MPLS', 'Fibre', 'SD-WAN')),
    CONSTRAINT CK_Liaison_Cap   CHECK (Capacite_Mbps > 0),
    CONSTRAINT CK_Liaison_Sites CHECK (SiteSourceID <> SiteCibleID),
    CONSTRAINT FK_Liaison_Src   FOREIGN KEY (SiteSourceID) REFERENCES Site(SiteID),
    CONSTRAINT FK_Liaison_Dst   FOREIGN KEY (SiteCibleID)  REFERENCES Site(SiteID)
);

CREATE TABLE InterfaceReseau (
    InterfaceID   INT         NOT NULL,
    NomInterface  VARCHAR(30) NOT NULL,
    BandePassante INT         NOT NULL,
    StatutAdmin   VARCHAR(10) NOT NULL,
    RouterID      INT         NOT NULL,
    LiaisonID     INT         NOT NULL,
    CONSTRAINT PK_Interface       PRIMARY KEY (InterfaceID),
    CONSTRAINT UQ_Router_Intf     UNIQUE (RouterID, NomInterface),
    CONSTRAINT CK_Interface_BP    CHECK (BandePassante > 0),
    CONSTRAINT CK_Interface_Stat  CHECK (StatutAdmin IN ('UP', 'DOWN')),
    CONSTRAINT FK_Interface_Rtr   FOREIGN KEY (RouterID)  REFERENCES Routeur(RouterID),
    CONSTRAINT FK_Interface_Lnk   FOREIGN KEY (LiaisonID) REFERENCES LiaisonWAN(LiaisonID)
);

CREATE TABLE ReleveTrafic (
    ReleveID          BIGINT        NOT NULL,
    DateHeureReleve   DATETIME2(0)  NOT NULL,
    DebitEntrant_Mbps DECIMAL(10,2) NOT NULL,
    DebitSortant_Mbps DECIMAL(10,2) NOT NULL,
    OctetsEntrants    BIGINT        NOT NULL,
    OctetsSortants    BIGINT        NOT NULL,
    TauxErreur_Pct    DECIMAL(5,2)  NOT NULL,
    InterfaceID       INT           NOT NULL,
    CONSTRAINT PK_ReleveTrafic    PRIMARY KEY (ReleveID),
    CONSTRAINT CK_Releve_Debits   CHECK (DebitEntrant_Mbps >= 0 AND DebitSortant_Mbps >= 0),
    CONSTRAINT CK_Releve_Octets   CHECK (OctetsEntrants >= 0 AND OctetsSortants >= 0),
    CONSTRAINT CK_Releve_Erreur   CHECK (TauxErreur_Pct BETWEEN 0 AND 100),
    CONSTRAINT FK_Releve_Intf     FOREIGN KEY (InterfaceID) REFERENCES InterfaceReseau(InterfaceID)
);

CREATE INDEX IX_Releve_Date      ON ReleveTrafic (DateHeureReleve);
CREATE INDEX IX_Releve_Interface ON ReleveTrafic (InterfaceID);
GO
PRINT 'Base WAN_OLTP créée : 8 tables vides.';
GO
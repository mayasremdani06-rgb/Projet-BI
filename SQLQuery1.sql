use WAN_ODS
CREATE TABLE dbo.ETL_Log (
    IDLog          INT IDENTITY(1,1) PRIMARY KEY,
    IDLot          UNIQUEIDENTIFIER NOT NULL,
    Package        VARCHAR(100) NOT NULL,
    Etape          VARCHAR(100) NOT NULL,
    NbLus          INT NULL,
    NbCharges      INT NULL,
    NbCorriges     INT NULL,
    NbRejetes      INT NULL,
    NbQuarantaine  INT NULL,
    Statut         VARCHAR(20) NOT NULL,   -- SUCCES / ERREUR
    Message        NVARCHAR(500) NULL,
    DateLog        DATETIME2 NOT NULL DEFAULT SYSDATETIME()
);
ALTER TABLE dbo.ods_Rejet ADD Source VARCHAR(50) NULL;

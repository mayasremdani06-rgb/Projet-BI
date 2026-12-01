USE WAN_OLTP;
SELECT 'Region'          AS NomTable, COUNT(*) AS NbLignes FROM Region
UNION ALL SELECT 'Wilaya',          COUNT(*) FROM Wilaya
UNION ALL SELECT 'Commune',         COUNT(*) FROM Commune
UNION ALL SELECT 'Site',            COUNT(*) FROM Site
UNION ALL SELECT 'Routeur',         COUNT(*) FROM Routeur
UNION ALL SELECT 'LiaisonWAN',      COUNT(*) FROM LiaisonWAN
UNION ALL SELECT 'InterfaceReseau', COUNT(*) FROM InterfaceReseau
UNION ALL SELECT 'ReleveTrafic',    COUNT(*) FROM ReleveTrafic;
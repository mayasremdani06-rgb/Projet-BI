
## 1. Contexte et objectif
Le package charge l'entrepôt **`WAN_DW`** à partir de **`WAN_ODS`**.

| Élément | Valeur |
|---|---|
| Source | `WAN_ODS` (connexion `localhost.WAN_ODS`) |
| Cible | `WAN_DW` (connexion `localhost.WAN_DW`) |
| Dimensions | `Dim_Date`, `Dim_Liaison`, `Dim_Interface` |
| Faits | `Fait_Trafic`, `Fait_Prestataire` (2 faits, conforme au sujet) |
| Journal et quarantaine | `WAN_ODS.dbo.ETL_Log`, `WAN_ODS.dbo.ods_Quarantaine_Trafic` |

**Il n'existe pas de `Dim_Prestataire`.** Le prestataire est un attribut texte (`Prestataire`) de `Fait_Prestataire`. Aucune Recherche sur le prestataire n'est nécessaire. Le CSV ne contient qu'un seul prestataire (« Opérateur partenaire »).

Les dimensions `Dim_Date` et `Dim_Liaison` sont communes aux deux faits (dimensions conformes) : même définition, même clé de substitution, même règle de correspondance (`CodeLiaison` au format `LNK-001` à `LNK-060`).

### 1.1 Périmètre des données
* **30 sites sources et 1 centre** (`Data Center Principal Alger`).
* **60 liaisons** : chaque site source est relié au centre par 2 liaisons. Le centre est la **cible** (`NomSiteCible` dans `Dim_Liaison`) de toutes les liaisons. Son trafic n'est donc pas une ligne séparée : c'est le cumul des 60 liaisons.
* Période : janvier à juin 2026.

---

## 2. Contrôle de flux
**Huit tâches**, reliées dans cet ordre par des flèches vertes :

`vider_DW` → `Dim_Date` → `Dim_Liaison` → `Dim_Interface` → `Fait_Trafic` → `Fait_Prestataire` → `Prestataire_rejeter` → `journal_dw`

Les dimensions sont chargées **avant** les faits : sans elles, les Recherches ne trouvent rien et les clés étrangères échouent.

| Tâche | Rôle |
|---|---|
| `vider_DW` | Vide les faits, les dimensions et la quarantaine pour rendre le package réexécutable |
| `Dim_Date`, `Dim_Liaison`, `Dim_Interface` | Chargement des dimensions |
| `Fait_Trafic` | Flux de données du trafic (avec écriture de la quarantaine) |
| `Fait_Prestataire` | Flux de données du prestataire |
| `Prestataire_rejeter` | Trace des lignes du prestataire non chargées |
| `journal_dw` | Écriture des volumes dans `ETL_Log` |

### 2.1 Tâche `vider_DW` (tâche d'exécution de requêtes SQL)
* **Connexion :** `localhost.WAN_DW`.
* **SQLStatement :**
  ```sql
  DELETE FROM dbo.Fait_Prestataire;
  DELETE FROM dbo.Fait_Trafic;
  DELETE FROM dbo.Dim_Interface;
  DELETE FROM dbo.Dim_Liaison;
  DELETE FROM dbo.Dim_Date;
  ```
* L'ordre est obligatoire : faits d'abord, dimensions ensuite (clés étrangères). `TRUNCATE` est impossible sur une table référencée par une clé étrangère.
* La quarantaine du trafic (`WAN_ODS.dbo.ods_Quarantaine_Trafic`) doit aussi être vidée à chaque exécution, avec `DELETE FROM dbo.ods_Quarantaine_Trafic;` exécuté sur `WAN_ODS`. Le test de reproductibilité (§8) prouve qu'elle reste à 35 lignes après deux exécutions.
* **Piège rencontré :** si le champ `SQLStatement` contient encore le texte par défaut (« Configurez les propriétés nécessaires à l'exécution… »), l'erreur est `Syntaxe incorrecte vers 'propriétés'`. Il faut remplacer tout le texte par la requête ci-dessus.

---

## 3. Flux de données `Fait_Trafic`

### 3.1 Source OLE DB (`localhost.WAN_ODS`, Commande SQL)
```sql
WITH r AS (
    SELECT t.ReleveID, t.DateHeureReleve, t.DebitEntrant_Mbps, t.DebitSortant_Mbps,
           t.OctetsEntrants, t.OctetsSortants, t.TauxErreur_Pct, t.InterfaceID,
           i.BandePassante, UPPER(LTRIM(RTRIM(l.CodeLiaison))) AS CodeLiaison,
           ROW_NUMBER() OVER (PARTITION BY t.InterfaceID, t.DateHeureReleve
                              ORDER BY t.ReleveID) AS rn
    FROM dbo.ods_ReleveTrafic t
    JOIN dbo.ods_InterfaceReseau i ON i.InterfaceID = t.InterfaceID
    JOIN dbo.ods_LiaisonWAN l      ON l.LiaisonID  = i.LiaisonID
)
SELECT ReleveID,
       CAST(CONVERT(CHAR(8), DateHeureReleve, 112) AS INT) AS DateKey,
       DateHeureReleve,
       CodeLiaison, InterfaceID,
       DebitEntrant_Mbps, DebitSortant_Mbps, OctetsEntrants, OctetsSortants, TauxErreur_Pct
FROM r
WHERE rn = 1
  AND DebitEntrant_Mbps <= BandePassante AND DebitSortant_Mbps <= BandePassante
  AND TauxErreur_Pct <= 50
  AND NOT (DebitEntrant_Mbps = 0 AND DebitSortant_Mbps = 0);
```
* `r` est une **CTE** (résultat intermédiaire nommé) : elle joint les 3 tables et calcule `rn`, le numéro qui repère les doublons (même interface, même horodatage).
* `rn = 1` supprime les doublons, ce qui évite le double comptage.
* Les relevés « octets nuls avec débit positif » restent dans le fait : ce sont des **alertes** (guide 02, §1.2), pas des rejets.
* Les seuils (50 % d'erreur, débit ≤ bande passante, relevé non nul) sont des règles de gestion à justifier dans le rapport.
* Les relevés exclus par les trois derniers filtres sont écrits dans `ods_Quarantaine_Trafic` avec leur motif (voir §5).

### 3.2 Recherche 1 : `InterfaceKey`
* **General :** cache **Full**, connexion OLE DB, lignes sans correspondance redirigées vers la **sortie sans correspondance**.
* **Connection :** `localhost.WAN_DW`, requête :
  ```sql
  SELECT InterfaceKey, InterfaceID FROM dbo.Dim_Interface
  ```
* **Columns :** jointure `InterfaceID` → `InterfaceID` ; cocher **uniquement** `InterfaceKey` (`<add as new column>`).

### 3.3 Recherche 2 : `LiaisonKey`
* Même configuration, avec :
  ```sql
  SELECT LiaisonKey, CodeLiaison FROM dbo.Dim_Liaison
  ```
* **Columns :** jointure `CodeLiaison` → `CodeLiaison` ; cocher **uniquement** `LiaisonKey`.
* La comparaison du cache complet est sensible à la casse : `Dim_Liaison.CodeLiaison` doit être au format `LNK-001`.

### 3.4 Destination OLE DB
* Connexion `localhost.WAN_DW`, table **`dbo.Fait_Trafic`** (et non `Fact_...`), branchée sur la sortie **avec correspondance** (« Lookup Match Output »).

| Entrée | Destination |
|---|---|
| `ReleveID` | `ReleveID` |
| `DateKey` | `DateKey` |
| `LiaisonKey` | `LiaisonKey` |
| `InterfaceKey` | `InterfaceKey` |
| `DateHeureReleve` | `DateHeureReleve` |
| `DebitEntrant_Mbps`, `DebitSortant_Mbps` | mêmes noms |
| `OctetsEntrants`, `OctetsSortants` | mêmes noms |
| `TauxErreur_Pct` | `TauxErreur_Pct` |

* Si la table de faits possède aussi `HeureReleve` (non nullable), ajouter à la source `CAST(DATEPART(HOUR, DateHeureReleve) AS TINYINT) AS HeureReleve` et la mapper.
* `DateKey` est calculé dans la requête (AAAAMMJJ) : pas de Recherche sur `Dim_Date`, mais elle doit couvrir janvier à juin 2026 (clé étrangère).

---

## 4. Flux de données `Fait_Prestataire`

### 4.1 Source OLE DB (`localhost.WAN_ODS`, Commande SQL)
```sql
SELECT CAST(r.RefReleveExterne AS NVARCHAR(50))          AS RefReleveExterne,
       CAST(CONVERT(CHAR(8), r.DateReleve, 112) AS INT)  AS DateKey,
       UPPER(LTRIM(RTRIM(r.CodeLiaison)))                AS CodeLiaison,
       r.Prestataire,
       r.Capacite_Mbps, r.Occupation_Pct, r.Perte_Pct
FROM dbo.ods_RelevePrestataire r;
```
* Les noms de colonnes de `ods_RelevePrestataire` sont ceux de la table **nettoyée** (`RefReleveExterne`, `DateReleve`, `CodeLiaison`, `StatutReleve`...), différents du CSV (`Ref_Releve_Externe`, `Date_Releve`...).
* `StatutReleve`, `NomFichier` et `DateChargement` sont omis : `Fait_Prestataire` n'a pas ces colonnes.
* Le `CAST(... AS NVARCHAR(50))` est obligatoire : `RefReleveExterne` est en `varchar` dans l'ODS et en `nvarchar` dans le fait. Sans lui, l'erreur est `Column "RefReleveExterne" cannot convert between unicode and non-unicode string data types`.
* Après un changement de type dans la requête, la métadonnée de la source peut rester périmée. En cas de croix rouge persistante, recréer la source (connexion `localhost.WAN_ODS`, pas `WAN_DW`).

### 4.2 Recherche `LiaisonKey` (une seule Recherche)
* Cache **Full**, sans correspondance redirigée vers la sortie dédiée.
* Connexion `localhost.WAN_DW`, requête `SELECT LiaisonKey, CodeLiaison FROM dbo.Dim_Liaison`.
* Jointure `CodeLiaison` → `CodeLiaison`, sortie `LiaisonKey`.

### 4.3 Destination OLE DB
* Connexion `localhost.WAN_DW`, table **`dbo.Fait_Prestataire`**, sortie avec correspondance.

| Entrée | Destination |
|---|---|
| `LiaisonKey` | `LiaisonKey` |
| `DateKey` | `DateKey` |
| `RefReleveExterne` | `RefReleveExterne` |
| `Prestataire` | `Prestataire` |
| `Capacite_Mbps`, `Occupation_Pct`, `Perte_Pct` | mêmes noms |

**Granularité :** un relevé du prestataire par liaison et par mois. Le CSV officiel est **partiel** : 94 relevés chargés, soit 1 ou 2 par liaison, sur 57 liaisons (LNK-043, LNK-052 et LNK-053 n'ont aucun relevé). Il n'y a donc pas de couverture complète 60 liaisons × 6 mois (360 combinaisons possibles).

### 4.4 Tâche `Prestataire_rejeter`
Elle conserve la trace des lignes du prestataire qui ne sont pas chargées dans `Fait_Prestataire`. Dans la version actuelle, le nettoyage du CSV (package 02) a déjà isolé **4 lignes en quarantaine** et **2 lignes rejetées**, d'où 0 rejet et 0 quarantaine dans le journal du package 03.

---

## 5. Sorties « sans correspondance », quarantaine et journalisation

### 5.1 Sorties « sans correspondance »
Les sorties des Recherches restent à **0 ligne** (validé). Sinon, il faudrait les relier à une table de rejet pour qu'aucune ligne ne disparaisse sans trace.

### 5.2 Quarantaine du trafic : `ods_Quarantaine_Trafic`
Le sujet (partie C.3) demande de rejeter ou mettre en quarantaine les anomalies. Les relevés de trafic aberrants sont écrits dans `WAN_ODS.dbo.ods_Quarantaine_Trafic`, avec une colonne `Motif`.

Contenu observé (35 lignes) :

| Motif | Nombre |
|---|---|
| Débit supérieur à la bande passante | 15 |
| Taux d'erreur aberrant | 10 |
| Relevé à zéro | 10 |
| **Total** | **35** |

Contrôle :
```sql
SELECT Motif, COUNT(*) AS nb
FROM WAN_ODS.dbo.ods_Quarantaine_Trafic
GROUP BY Motif;
```
Les soulignés rouges d'IntelliSense dans SSMS (« Nom de colonne Motif non valide ») sont un faux problème : le cache d'IntelliSense est périmé. `Ctrl+Maj+R` l'actualise, et la requête s'exécute correctement.

### 5.3 Journal : `ETL_Log`
Table `WAN_ODS.dbo.ETL_Log`, colonnes : `IDLog`, `Etape`, `NbLus`, `NbCharges`, `NbRejetes`, `NbQuarantaine`, `Statut`, `Message`.

Dernières lignes observées :

| Étape | NbLus | NbCharges | NbRejetes | NbQuarantaine | Statut | Message |
|---|---|---|---|---|---|---|
| `Fait_Prestataire` | 94 | 94 | 0 | 0 | OK | Données déjà nettoyées par 02_Staging_Nettoyage_CSV |
| `Fait_Trafic` | 65 150 | 65 085 | 30 | 35 | OK | Doublons supprimés : 30 ; alertes octets nuls conservées |

Consultation :
```sql
SELECT TOP 2 Etape, NbLus, NbCharges, NbRejetes, NbQuarantaine, Statut, Message
FROM WAN_ODS.dbo.ETL_Log ORDER BY IDLog DESC;
```

---

## 6. Ordre d'exécution global
1. Copier le CSV officiel `releves_prestataire_liaisons.csv` (100 lignes de données) dans `03_Sources_CSV`. **Il reste intact** : toutes les corrections se font dans l'ETL.
2. `01_WAN_OLTP_creation.sql` (SSMS), puis `python .\01_OLTP\02_alimenter_WAN_OLTP.py`.
3. `01_Extraction_OLTP.dtsx`.
4. `02_Staging_Nettoyage_CSV.dtsx`.
5. **`03_Chargement_DW.dtsx`** (ce guide).

> L'ancienne consigne « régénérer le CSV du prestataire (362 lignes) » est **supprimée** : le fichier officiel fourni avec le sujet ne contient que 100 lignes, et il ne faut pas fabriquer d'autres données.

### 6.1 Contrainte `CK_Site_Type`
Le script Python envoie 5 types de site. La contrainte de `Site` doit donc les accepter tous, dans `01_WAN_OLTP_creation.sql` et dans la base :
```sql
ALTER TABLE dbo.Site DROP CONSTRAINT CK_Site_Type;
ALTER TABLE dbo.Site ADD CONSTRAINT CK_Site_Type
  CHECK (TypeSite IN (N'Data Center', N'Siège', N'Agence régionale', N'Agence', N'Petite agence'));
```
Une contrainte à 3 valeurs (`Agence régionale`, `Siège`, `Data Center`) fait échouer l'insertion dans `Site`.

---

## 7. Volumes validés (15/12/2026)

| Table | Volume | Commentaire |
|---|---|---|
| `Dim_Date` | 365 | année 2026, couvre janvier à juin |
| `Dim_Liaison` | 60 | 60 attendues |
| `Dim_Interface` | 60 | 60 attendues |
| `Fait_Trafic` | **65 085** | 65 150 lus − 30 doublons − 35 quarantaine |
| `Fait_Prestataire` | **94** | CSV officiel de 100 lignes : 94 chargées, 4 en quarantaine, 2 rejetées |
| `ods_Quarantaine_Trafic` | 35 | 15 + 10 + 10 |

### 7.1 Bilan des enregistrements (pour le rapport)

| Source | Lus | Rejetés | Quarantaine | Chargés |
|---|---|---|---|---|
| CSV prestataire (étape 02) | 100 | 2 | 4 | 94 |
| Trafic OLTP (étape 03) | 65 150 | 30 (doublons) | 35 | 65 085 |

Ajouter la colonne « corrigés » pour le CSV : nombre de valeurs harmonisées dans le package 02 (casse et format du code liaison, formats de date, etc.), à compter par une requête sur l'ODS.

---

## 8. Checklist de validation
* [x] Aucune croix rouge sur les huit tâches du contrôle de flux ni sur les composants des flux de données.
* [x] `vider_DW` contient bien les `DELETE` (pas le texte par défaut) et utilise `localhost.WAN_DW`.
* [x] Les destinations pointent sur `Fait_Trafic` et `Fait_Prestataire`.
* [x] `Dim_Liaison` = 60 ; `Dim_Interface` = 60 ; `Dim_Date` couvre janvier à juin 2026.
* [x] `COUNT(*)` de `Fait_Prestataire` = `COUNT(*)` de `ods_RelevePrestataire` = 94.
* [x] Sorties « sans correspondance » à 0.
* [x] Réconciliation du trafic : 65 085 chargés + 30 doublons + 35 quarantaine = 65 150 lus.
* [x] Quarantaine (15 + 10 + 10 = 35) cohérente avec `NbQuarantaine` dans `ETL_Log`.
* [x] Quarantaine du trafic et journal `ETL_Log` en place.
* [x] **Reproductibilité** : après une seconde exécution, les volumes sont identiques.
* [ ] Package enregistré (`Ctrl+S`) et commit Git.

### 8.1 Test de reproductibilité (C.5 du sujet)
Relancer le package 03 sans rien changer, puis :
```sql
SELECT 'Fait_Trafic' t, COUNT(*) n FROM WAN_DW.dbo.Fait_Trafic
UNION ALL SELECT 'Fait_Prestataire', COUNT(*) FROM WAN_DW.dbo.Fait_Prestataire
UNION ALL SELECT 'Dim_Liaison', COUNT(*) FROM WAN_DW.dbo.Dim_Liaison
UNION ALL SELECT 'Dim_Interface', COUNT(*) FROM WAN_DW.dbo.Dim_Interface
UNION ALL SELECT 'Quarantaine', COUNT(*) FROM WAN_ODS.dbo.ods_Quarantaine_Trafic;
```
**Résultat obtenu : 65 085 / 94 / 60 / 60 / 35**, identique après la deuxième exécution. Pas de double comptage, quarantaine réinitialisée à chaque exécution.

---

## 9. Partie D : exploitation décisionnelle

Toutes les requêtes s'exécutent dans SSMS sur `WAN_DW`. À enregistrer dans un dossier `05_Requetes`.

### 9.1 Les cinq requêtes analytiques

**Q1. Variation du trafic par mois et par site source**
```sql
USE WAN_DW;
SELECT d.Annee, d.NumMois, d.NomMois, l.NomSiteSource,
       ROUND(AVG(f.DebitEntrant_Mbps),2) AS DebitEntrantMoy,
       ROUND(AVG(f.DebitSortant_Mbps),2) AS DebitSortantMoy,
       MAX(f.DebitEntrant_Mbps)          AS PicEntrant
FROM dbo.Fait_Trafic f
JOIN dbo.Dim_Date    d ON d.DateKey    = f.DateKey
JOIN dbo.Dim_Liaison l ON l.LiaisonKey = f.LiaisonKey
GROUP BY d.Annee, d.NumMois, d.NomMois, l.NomSiteSource
ORDER BY l.NomSiteSource, d.NumMois;
```
Résultat : 30 sites × 6 mois = 180 lignes, sans trou.

**Q2. Top 10 des liaisons par utilisation de la bande passante**
```sql
SELECT TOP 10 l.CodeLiaison, l.NomSiteSource, i.BandePassante,
       ROUND(AVG(f.DebitEntrant_Mbps),2) AS DebitMoy,
       ROUND(100.0*AVG(f.DebitEntrant_Mbps)/i.BandePassante,1) AS UtilisationMoy_Pct,
       ROUND(100.0*MAX(f.DebitEntrant_Mbps)/i.BandePassante,1) AS UtilisationPic_Pct
FROM dbo.Fait_Trafic f
JOIN dbo.Dim_Liaison   l ON l.LiaisonKey   = f.LiaisonKey
JOIN dbo.Dim_Interface i ON i.InterfaceKey = f.InterfaceKey
GROUP BY l.CodeLiaison, l.NomSiteSource, i.BandePassante
ORDER BY UtilisationMoy_Pct DESC;
```

**Q3. Occupation déclarée par le prestataire, par liaison et par mois**
```sql
SELECT l.CodeLiaison, d.NumMois, d.NomMois, p.Prestataire,
       p.Capacite_Mbps, p.Occupation_Pct, p.Perte_Pct
FROM dbo.Fait_Prestataire p
JOIN dbo.Dim_Liaison l ON l.LiaisonKey = p.LiaisonKey
JOIN dbo.Dim_Date    d ON d.DateKey    = p.DateKey
ORDER BY l.CodeLiaison, d.NumMois;
```
Résultat : 94 lignes.

**Q4. Liaisons en saturation ou à pertes élevées (seuils : occupation ≥ 80 %, perte ≥ 3 %)**
```sql
SELECT l.CodeLiaison, l.NomSiteSource,
       COUNT(*) AS NbReleves,
       SUM(CASE WHEN p.Occupation_Pct >= 80 THEN 1 ELSE 0 END) AS NbSaturations,
       SUM(CASE WHEN p.Perte_Pct >= 3 THEN 1 ELSE 0 END)       AS NbPertesElevees,
       MAX(p.Occupation_Pct) AS OccupationMax,
       MAX(p.Perte_Pct)      AS PerteMax
FROM dbo.Fait_Prestataire p
JOIN dbo.Dim_Liaison l ON l.LiaisonKey = p.LiaisonKey
GROUP BY l.CodeLiaison, l.NomSiteSource
HAVING SUM(CASE WHEN p.Occupation_Pct >= 80 OR p.Perte_Pct >= 3 THEN 1 ELSE 0 END) > 0
ORDER BY NbSaturations DESC, NbPertesElevees DESC;
```
Résultat : 27 liaisons ressortent. Le seuil de perte a été relevé de 2 % à **3 %**, car à 2 % environ la moitié des relevés dépassaient le seuil et il ne discriminait plus rien.

**Q5. Rapprochement trafic OLTP et prestataire (par liaison et par mois)**
```sql
USE WAN_DW;
WITH t AS (
  SELECT f.LiaisonKey, d.MoisKey,
         AVG(f.DebitEntrant_Mbps) AS DebitMoy,
         AVG(f.TauxErreur_Pct)    AS ErreurMoy
  FROM dbo.Fait_Trafic f
  JOIN dbo.Dim_Date d ON d.DateKey = f.DateKey
  GROUP BY f.LiaisonKey, d.MoisKey),
p AS (
  SELECT f.LiaisonKey, d.MoisKey,
         AVG(f.Occupation_Pct) AS OccupationMoy,
         AVG(f.Perte_Pct)      AS PerteMoy
  FROM dbo.Fait_Prestataire f
  JOIN dbo.Dim_Date d ON d.DateKey = f.DateKey
  GROUP BY f.LiaisonKey, d.MoisKey)
SELECT l.CodeLiaison, t.MoisKey,
       ROUND(t.DebitMoy,2)      AS DebitMoyOLTP,
       ROUND(t.ErreurMoy,3)     AS ErreurMoyOLTP,
       ROUND(p.OccupationMoy,1) AS OccupationPrestataire,
       ROUND(p.PerteMoy,2)      AS PertePrestataire
FROM t
JOIN p ON p.LiaisonKey = t.LiaisonKey AND p.MoisKey = t.MoisKey
JOIN dbo.Dim_Liaison l ON l.LiaisonKey = t.LiaisonKey
ORDER BY l.CodeLiaison, t.MoisKey;
```
Le trafic est agrégé **avant** la jointure pour éviter le double comptage. Résultat : 94 lignes (une par relevé du prestataire). La jointure est interne : seuls les liaisons et mois présents dans les deux sources apparaissent.

**Requête complémentaire : trafic du centre**
```sql
SELECT d.NumMois, d.NomMois, l.NomSiteCible,
       ROUND(SUM(f.DebitEntrant_Mbps)/COUNT(DISTINCT f.DateHeureReleve),2) AS DebitCumuleMoy
FROM WAN_DW.dbo.Fait_Trafic f
JOIN WAN_DW.dbo.Dim_Date d    ON d.DateKey = f.DateKey
JOIN WAN_DW.dbo.Dim_Liaison l ON l.LiaisonKey = f.LiaisonKey
GROUP BY d.NumMois, d.NomMois, l.NomSiteCible
ORDER BY d.NumMois;
```

**Requête complémentaire : pic cumulé du centre**
```sql
USE WAN_DW;
WITH c AS (
  SELECT DateHeureReleve, SUM(DebitEntrant_Mbps) AS Cumul
  FROM dbo.Fait_Trafic
  GROUP BY DateHeureReleve)
SELECT ROUND(MAX(Cumul),0) AS PicCumule_Mbps,
       ROUND(AVG(Cumul),0) AS MoyCumule_Mbps,
       (SELECT SUM(BandePassante) FROM dbo.Dim_Interface) AS CapaciteTotale_Mbps
FROM c;
```

### 9.2 Les quatre KPI

```sql
-- KPI 1 : taux d'utilisation moyen de la bande passante (%)
SELECT ROUND(100.0*AVG(f.DebitEntrant_Mbps/i.BandePassante),2) AS KPI1_Utilisation_Pct
FROM dbo.Fait_Trafic f JOIN dbo.Dim_Interface i ON i.InterfaceKey = f.InterfaceKey;

-- KPI 2 : taux d'erreur moyen (%)
SELECT ROUND(AVG(TauxErreur_Pct),3) AS KPI2_TauxErreurMoy FROM dbo.Fait_Trafic;

-- KPI 3 : occupation moyenne déclarée par le prestataire (%)
SELECT ROUND(AVG(Occupation_Pct),2) AS KPI3_OccupationMoy FROM dbo.Fait_Prestataire;

-- KPI 4 : % de liaisons avec au moins un relevé saturé (occupation >= 80 %)
SELECT ROUND(100.0*COUNT(DISTINCT CASE WHEN Occupation_Pct >= 80 THEN LiaisonKey END)
             / COUNT(DISTINCT LiaisonKey),1) AS KPI4_LiaisonsSaturees_Pct
FROM dbo.Fait_Prestataire;
```

| KPI | Valeur | Source |
|---|---|---|
| KPI 1 : utilisation moyenne de la bande passante | **12,14 %** | trafic OLTP |
| KPI 2 : taux d'erreur moyen | **0,751 %** | trafic OLTP |
| KPI 3 : occupation moyenne déclarée | **61,06 %** | prestataire |
| KPI 4 : liaisons avec au moins un relevé saturé | **31,6 %** (18 sur 57) | prestataire |

* Le KPI 4 se calcule sur les **57 liaisons couvertes par le prestataire**, pas sur les 60.
* Le KPI 1 est la moyenne des taux de chaque relevé. Il diffère du rapport global « moyenne cumulée / capacité totale » (15,7 %, voir §9.3).

### 9.3 Résultats et constats

**Q1 : trafic par mois et par site**
* **Trois gros sites** : Tizi Ouzou (118,9 → 130,3 Mbps, **+9,6 %**), Oran (117,8 → 128,7, **+9,3 %**), Alger (120,4 → 126,9, +5,4 %).
* Autres hausses : Djelfa +8,1 %, Annaba +5,9 %.
* Plusieurs sites sont stables (moins de 2 %) : Adrar, Biskra, Ghardaïa, Tiaret, Constantine, Sétif, Batna, Chlef, Boumerdès.
* Même profil partout : baisse en mai, maximum en juin. Le trafic entrant et le trafic sortant sont presque égaux.
* Les pics valent environ 4 fois la moyenne (Alger, juin : 504 contre 127 Mbps).

**Trafic du centre (par mois)**

| Mois | Débit cumulé moyen (Mbps) |
|---|---|
| Janvier | 2 233 |
| Février | 2 248 |
| Mars | 2 275 |
| Avril | 2 326 |
| Mai | 2 289 |
| Juin | 2 351 |

Croissance de +5,3 % sur la période. Contrôle de cohérence : la somme des débits moyens des 30 sites en janvier donne environ 2 237 Mbps (2 liaisons par site), contre 2 233 pour le centre.

**Pic cumulé du centre**

| Indicateur | Valeur | Rapport à la capacité totale (14 600 Mbps) |
|---|---|---|
| Pic cumulé | 4 076 Mbps | 27,9 % |
| Moyenne cumulée | 2 287 Mbps | 15,7 % |

Les pics individuels ne sont pas simultanés : le pic individuel le plus fort est de 54 % (Q2), alors que le pic cumulé n'atteint que 28 %.

**Q2 : top 10 d'utilisation**
* Utilisation moyenne maximale : **26,0 %** (LNK-007, LNK-011, LNK-017). Pic maximal : **53,8 %** (LNK-017).
* Le top 10 est compris entre 23 % et 26 % : la capacité a été attribuée proportionnellement au trafic, aucune liaison n'est proche de la saturation côté mesures internes.
* Les liaisons de 100 Mbps (Ghardaïa, Adrar, Tiaret) sont à environ 25 % en moyenne et 53 % en pic, avec peu de marge absolue.
* LNK-003 (Tizi Ouzou, 1 000 Mbps) : 23 % en moyenne et 51 % en pic.

**Q3 et Q4 : prestataire**
* 57 liaisons sur 60 couvertes (LNK-043, 052 et 053 absentes).
* **18 liaisons** ont au moins un relevé ≥ 80 % d'occupation (31,6 % des liaisons couvertes).
* Saturation répétée (2 relevés sur 2) : **LNK-017** (83 % et 88 %) et **LNK-004** (96 % et 85 %).
* **6 liaisons cumulent saturation et perte ≥ 3 % dans un même relevé** :

| Liaison | Site | Mois | Occupation | Perte |
|---|---|---|---|---|
| LNK-003 | Tizi Ouzou | Janvier | 96 % | 3,5 % |
| LNK-005 | Oran | Juin | 83 % | 3,3 % |
| LNK-010 | Annaba | Janvier | 88 % | 3,5 % |
| LNK-016 | Blida | Février | 97 % | 3,1 % |
| LNK-017 | Batna | Avril | 88 % | 3,1 % |
| LNK-028 | Bouira | Avril | 93 % | 3,0 % |

* **9 liaisons à pertes ≥ 3 % sans saturation** : LNK-058, 048, 020, 021, 024, 013, 027, 035, 036. Une hausse de bande passante ne réglerait pas le problème.
* Sites avec deux liaisons touchées : Tizi Ouzou (003 et 004), Batna (017 et 018), Oran (005 et 006), Skikda (033 et 034), Medea (025 et 026).
* LNK-028, 045, 056 et 058 n'ont qu'un relevé : signal à confirmer.

**Q5 : rapprochement des deux sources**
* Occupation déclarée et trafic mesuré **ne sont pas corrélés** : LNK-016 est à 97 % chez le prestataire pour 7,3 Mbps de trafic mesuré, LNK-004 à 96 % pour 17,7 Mbps, tandis que LNK-005 et LNK-003 (218 à 230 Mbps) sont déclarées à 36 %.
* Le taux d'erreur OLTP dépend de la liaison (groupes stables de 0,3 % à 1,9 %), pas des pertes déclarées par le prestataire (exemple : LNK-020, mars, 3,4 % de perte déclarée pour 0,48 % d'erreur mesurée).
* `Capacite_Mbps` varie d'un mois à l'autre pour une même liaison (LNK-001 : 200 puis 500 ; LNK-002 : 500 puis 100) et diffère de la bande passante OLTP (LNK-007 : 500 en OLTP contre 200 et 100 chez le prestataire).

---

## 10. Recommandations

1. **Traiter en priorité les liaisons à saturation répétée ou cumulée.** LNK-017 et LNK-004 sont saturées sur leurs 2 relevés. LNK-003, 005, 010, 016, 017 et 028 cumulent saturation (≥ 80 %) et pertes (≥ 3 %). Action : demander au prestataire le détail de ces relevés et étudier une hausse de capacité ou un rééquilibrage, en commençant par LNK-003 (Tizi Ouzou, plus forte croissance : +9,6 %).
2. **Contrôler la qualité des 9 liaisons à pertes élevées sans saturation** (LNK-058, 048, 020, 021, 024, 013, 027, 035, 036). L'occupation y est inférieure à 80 % : il faut un contrôle de la ligne, pas plus de bande passante.
3. **Ne pas augmenter la capacité sur la seule base des mesures internes.** Utilisation moyenne de 12 %, maximum de 54 % par liaison, pic cumulé du centre à 28 %. Le suivi doit porter sur les pics, avec une vigilance sur Tizi Ouzou, Oran et les liaisons de 100 Mbps.
4. **Réconcilier les deux sources avant toute décision chiffrée.** Faire valider avec le prestataire la définition de l'occupation et la capacité contractuelle, et lui faire couvrir les liaisons absentes (LNK-043, 052, 053).

Toutes ces recommandations sont descriptives : aucune prédiction n'est utilisée.

---

## 11. Limites des rapprochements et des comparaisons
* **Échantillon prestataire partiel :** 94 relevés, 1 ou 2 par liaison, 57 liaisons sur 60. Q5 couvre 94 combinaisons liaison/mois sur 360 possibles (environ 26 %). Aucune corrélation fiable ne peut être calculée.
* **Un seul prestataire :** aucune comparaison entre prestataires.
* **Sources non comparables :** l'occupation déclarée (prestataire) et le débit mesuré (OLTP) ne mesurent pas la même chose, ou pas sur la même base. Ne pas les additionner. Comparaison descriptive uniquement.
* **Capacités incohérentes :** `Capacite_Mbps` change d'un mois à l'autre et diffère de la bande passante OLTP. Raisonner en pourcentages, pas en Mbps absolus.
* **Débit entrant uniquement** dans Q2, KPI 1 et le pic cumulé (le sortant est presque identique).
* **Capacité du centre :** somme des bandes passantes des 60 interfaces. La capacité réelle (routeurs, liens amont) n'est pas dans les données : ordre de grandeur seulement.
* **Filtrage :** les horodatages où des relevés ont été supprimés (doublons, quarantaine) peuvent sous-estimer légèrement le cumul.
* **Seuils** (80 % d'occupation, 3 % de perte, 50 % d'erreur) : règles de gestion à justifier dans le rapport.
* **Aucune analyse prédictive**, conformément au sujet.

---

## 12. Reste à faire
* `Ctrl+S` sur les trois packages, commit Git, scripts SQL dans `05_Requetes`.
* **Tableau de bord** : 4 cartes KPI, courbe du trafic mensuel par site (Q1), barres du top 10 (Q2), tableau des liaisons prioritaires (Q4), courbe du cumul du centre.
* **Rapport** : contexte, modèles OLTP et multidimensionnel, dimensions conformes, ETL, règles de qualité, bilan des enregistrements, analyses, recommandations, limites.
* **Livrables** : scripts, notice de reproduction (§6), CSV original intact, présentation et démonstration.

# -*- coding: utf-8 -*-
"""
Alimentation de WAN_OLTP (projet BI 04) - version 30 sites / 60 liaisons.

  - 30 sites + 1 Data Center (Alger, SiteID 1) = 31 lignes dans Site.
    Les 60 liaisons partent des 30 sites et ont toutes pour cible le Data Center (SiteID 1).
  - 2 liaisons par site (hors Data Center) : 1 Principale + 1 Secours  => LNK-001 .. LNK-060
        LNK-(2i-1) = principale du site i ; LNK-(2i) = secours du site i
  - Capacites : 1000 / 500 / 200 / 100 Mbps (fixe par liaison, selon la classe du site)
  - Types de liaison : MPLS / Fibre / SD-WAN (selon le site)
  - 1 releve toutes les 4 h du 01/01/2026 au 30/06/2026 (reproductible : seed fixe)

Prerequis : executer 01_WAN_OLTP_creation.sql (version modifiee) avant ce script.
Option --dry-run : genere et controle les donnees sans se connecter a SQL Server.
"""
import sys
import random
from datetime import datetime, timedelta

SERVER = r"localhost"
DATABASE = "WAN_OLTP"
CONN_STR = (
    "DRIVER={ODBC Driver 18 for SQL Server};"
    f"SERVER={SERVER};DATABASE={DATABASE};"
    "Trusted_Connection=yes;TrustServerCertificate=yes;"
)

REGIONS = [(1, "Centre"), (2, "Est"), (3, "Ouest"), (4, "Sud")]

# (code wilaya, nom wilaya, id region, type de site, classe)
# classe -> capacite de la liaison principale
CLASSES = {
    "DC":  dict(cap=1000, charge=(0.55, 0.85)),   # Data Center / Siege
    "REG": dict(cap=500,  charge=(0.45, 0.80)),   # Agence regionale
    "AG":  dict(cap=200,  charge=(0.35, 0.75)),   # Agence
    "PA":  dict(cap=100,  charge=(0.25, 0.70)),   # Petite agence
}
CAP_SECOURS = {1000: 500, 500: 200, 200: 100, 100: 100}

# L'ordre fixe le SiteID (1..30) et donc les codes liaison : NE PAS le modifier
# sans regenerer le CSV prestataire.
SITES_DEF = [
    (16, "Alger", 1, "Siège", "DC"),
    (15, "Tizi Ouzou", 1, "Siège", "DC"),
    (31, "Oran", 3, "Siège", "DC"),
    (25, "Constantine", 2, "Agence régionale", "REG"),
    (23, "Annaba", 2, "Agence régionale", "REG"),
    (19, "Setif", 2, "Agence régionale", "REG"),
    (6, "Bejaia", 1, "Agence régionale", "REG"),
    (9, "Blida", 1, "Agence régionale", "REG"),
    (5, "Batna", 2, "Agence régionale", "REG"),
    (30, "Ouargla", 4, "Agence régionale", "REG"),
    (13, "Tlemcen", 3, "Agence", "AG"),
    (7, "Biskra", 2, "Agence", "AG"),
    (26, "Medea", 1, "Agence", "AG"),
    (10, "Bouira", 1, "Agence", "AG"),
    (35, "Boumerdes", 1, "Agence", "AG"),
    (18, "Jijel", 2, "Agence", "AG"),
    (21, "Skikda", 2, "Agence", "AG"),
    (27, "Mostaganem", 3, "Agence", "AG"),
    (2, "Chlef", 3, "Agence", "AG"),
    (17, "Djelfa", 1, "Agence", "AG"),
    (3, "Laghouat", 4, "Agence", "AG"),
    (22, "Sidi Bel Abbes", 3, "Agence", "AG"),
    (47, "Ghardaia", 4, "Petite agence", "PA"),
    (8, "Bechar", 4, "Petite agence", "PA"),
    (11, "Tamanrasset", 4, "Petite agence", "PA"),
    (1, "Adrar", 4, "Petite agence", "PA"),
    (12, "Tebessa", 2, "Petite agence", "PA"),
    (20, "Saida", 3, "Petite agence", "PA"),
    (14, "Tiaret", 3, "Petite agence", "PA"),
    (39, "El Oued", 4, "Petite agence", "PA"),
]
PREFIXE = {"Data Center": "DC", "Siège": "SG", "Agence régionale": "AR",
           "Agence": "AG", "Petite agence": "PA"}

ID_DC = 1   # SiteID du Data Center (Alger) ; les 30 sites ont les SiteID 2 a 31

# (rang = numero du site parmi les 30, 1..30 ; SiteID = rang + 1)
# Principales qui saturent aux heures de pointe (cas d'analyse : sous-dimensionnement)
SITES_CRITIQUES = {4, 6, 9, 12, 15, 19, 23, 26, 29}


def types_liaisons(site_id, classe):
    """(type principale, type secours) selon le site."""
    if classe == "DC":
        return "Fibre", "MPLS"
    if classe == "REG":
        return ("MPLS", "Fibre") if site_id <= 7 else ("MPLS", "SD-WAN")
    if classe == "AG":
        return ("MPLS", "SD-WAN") if site_id <= 16 else ("SD-WAN", "SD-WAN")
    return "SD-WAN", "SD-WAN"


def construire_referentiel():
    wilayas = [(w[0], w[1], w[2]) for w in SITES_DEF]
    communes = [(w[0] * 10 + 1, f"Commune Centre {w[1]}", w[0]) for w in SITES_DEF]
    sites, routeurs, liaisons, interfaces = [], [], [], []
    # 1) Data Center d'Alger = SiteID 1 (commune d'Alger = 161), cible de toutes les liaisons
    sites.append((ID_DC, f"DC-ALG-{ID_DC:02d}", "Data Center Principal Alger", "Data Center", 16 * 10 + 1))
    for k in (1, 2):
        routeurs.append(((ID_DC - 1) * 2 + k, f"RTR-DC-ALG-{ID_DC:02d}-{k:02d}",
                         f"10.250.{ID_DC}.{k}", "Cisco ISR 4451", ID_DC))
    # 2) Les 30 sites : rang i = 1..30, SiteID = i + 1
    for rang, (wcode, wnom, _, tsite, classe) in enumerate(SITES_DEF, start=1):
        sid = rang + 1
        code_site = f"{PREFIXE[tsite]}-{wnom.replace(" ", "")[:3].upper()}-{sid:02d}"
        sites.append((sid, code_site, f"Site {wnom}", tsite, wcode * 10 + 1))
        for k in (1, 2):
            routeurs.append(((sid - 1) * 2 + k, f"RTR-{code_site}-{k:02d}",
                             f"10.250.{sid}.{k}", "Cisco ISR 4451", sid))

        cap_p = CLASSES[classe]["cap"]
        t_p, t_s = types_liaisons(rang, classe)
        cible = ID_DC                          # toutes les liaisons convergent vers le Data Center
        for role, num, cap, typ in (("Principale", 2 * rang - 1, cap_p, t_p),
                                    ("Secours", 2 * rang, CAP_SECOURS[cap_p], t_s)):
            lid = num
            liaisons.append((lid, f"LNK-{lid:03d}", typ, cap, "Opérateur partenaire",
                             role, sid, cible))
            router_id = (sid - 1) * 2 + (1 if role == "Principale" else 2)
            interfaces.append((lid, "Gi0/0/0", cap, "UP", router_id, lid))
    return wilayas, communes, sites, routeurs, liaisons, interfaces


def generer_releves(liaisons):
    """Genere les releves (un par liaison toutes les 4 h) ; generateur."""
    random.seed(42)
    classe_site = {i + 1: SITES_DEF[i - 1][4] for i in range(1, 31)}   # cle = SiteID
    curr = datetime(2026, 1, 1, 0, 0, 0)
    fin = datetime(2026, 6, 30, 23, 59, 59)
    rid = 1
    while curr <= fin:
        pointe = 8 <= curr.hour <= 17
        semaine = curr.weekday() < 5            # en Algerie le week-end = ven/sam ; simplification
        croissance = 1 + 0.02 * (curr.month - 1)
        for (lid, code, typ, cap, _, role, src, _c) in liaisons:
            lo, hi = CLASSES[classe_site[src]]["charge"]
            critique = (src - 1) in SITES_CRITIQUES              # src = SiteID -> rang = SiteID - 1
            if role == "Principale":
                if critique and pointe:
                    load = random.uniform(0.82, 0.98)
                    err = round(random.uniform(1.8, 3.8), 2)
                elif pointe:
                    load = random.uniform(lo, hi) * croissance
                    err = round(random.uniform(0.05, 1.5), 2)
                else:
                    load = random.uniform(lo, hi) * random.uniform(0.25, 0.5)
                    err = round(random.uniform(0.05, 1.0), 2)
                if not semaine:
                    load *= 0.7
            else:                               # secours : faible trafic (supervision, bascule rare)
                load = random.uniform(0.02, 0.12)
                if critique and pointe and random.random() < 0.15:
                    load = random.uniform(0.15, 0.40)   # delestage partiel
                err = round(random.uniform(0.0, 0.6), 2)
            if typ == "SD-WAN":
                err = round(min(err + random.uniform(0.0, 0.4), 100), 2)
            load = min(load, 0.99)

            d_in = round(cap * load * random.uniform(0.45, 0.55), 2)
            d_out = round(cap * load * random.uniform(0.45, 0.55), 2)
            o_in = int(d_in * 125_000 * 14400)
            o_out = int(d_out * 125_000 * 14400)
            yield (rid, curr, d_in, d_out, o_in, o_out, err, lid)   # InterfaceID = LiaisonID
            rid += 1
        curr += timedelta(hours=4)


def controles(sites, routeurs, liaisons, interfaces):
    """Verifie en Python les contraintes metier avant insertion."""
    assert len(sites) == 31 and len(liaisons) == 60 and len(interfaces) == 60
    assert all(l[7] == ID_DC for l in liaisons)                # cible = Data Center
    assert sites[0][0] == 1 and sites[0][3] == "Data Center" and len(routeurs) == 62
    codes = [l[1] for l in liaisons]
    assert codes == [f"LNK-{i:03d}" for i in range(1, 61)]
    assert {l[3] for l in liaisons} == {100, 200, 500, 1000}
    assert {l[2] for l in liaisons} == {"MPLS", "Fibre", "SD-WAN"}
    for sid in range(2, 32):
        roles = sorted(l[5] for l in liaisons if l[6] == sid)
        assert roles == ["Principale", "Secours"], sid
    assert all(l[6] != l[7] for l in liaisons)
    assert len({(i[4], i[1]) for i in interfaces}) == 60       # UQ (RouterID, NomInterface)


def main(dry_run=False):
    wilayas, communes, sites, routeurs, liaisons, interfaces = construire_referentiel()
    controles(sites, routeurs, liaisons, interfaces)

    if dry_run:
        n = sum(1 for _ in generer_releves(liaisons))
        print(f"[DRY-RUN OK] {len(sites)} sites (dont 1 Data Center), {len(liaisons)} liaisons, {n} relevés.")
        return

    import pyodbc
    conn = pyodbc.connect(CONN_STR)
    cur = conn.cursor()
    cur.fast_executemany = True

    cur.execute("""
        DELETE FROM ReleveTrafic;  DELETE FROM InterfaceReseau; DELETE FROM LiaisonWAN;
        DELETE FROM Routeur;       DELETE FROM Site;            DELETE FROM Commune;
        DELETE FROM Wilaya;        DELETE FROM Region;
    """)
    cur.executemany("INSERT INTO Region (IDRegion, NomRegion) VALUES (?, ?)", REGIONS)
    cur.executemany("INSERT INTO Wilaya (IDWilaya, NomWilaya, IDRegion) VALUES (?, ?, ?)", wilayas)
    cur.executemany("INSERT INTO Commune (IDCommune, NomCommune, IDWilaya) VALUES (?, ?, ?)", communes)
    cur.executemany("INSERT INTO Site (SiteID, CodeSite, NomSite, TypeSite, IDCommune) VALUES (?, ?, ?, ?, ?)", sites)
    cur.executemany("INSERT INTO Routeur (RouterID, HostName, IPManagement, Modele, SiteID) VALUES (?, ?, ?, ?, ?)", routeurs)
    cur.executemany("""INSERT INTO LiaisonWAN (LiaisonID, CodeLiaison, TypeLiaison, Capacite_Mbps, Operateur,
                       SiteSourceID, SiteCibleID) VALUES (?, ?, ?, ?, ?, ?, ?)""",
                    [(l[0], l[1], l[2], l[3], l[4], l[6], l[7]) for l in liaisons])
    cur.executemany("""INSERT INTO InterfaceReseau (InterfaceID, NomInterface, BandePassante, StatutAdmin,
                       RouterID, LiaisonID) VALUES (?, ?, ?, ?, ?, ?)""", interfaces)

    sql = """INSERT INTO ReleveTrafic (ReleveID, DateHeureReleve, DebitEntrant_Mbps, DebitSortant_Mbps,
             OctetsEntrants, OctetsSortants, TauxErreur_Pct, InterfaceID) VALUES (?, ?, ?, ?, ?, ?, ?, ?)"""
    batch, total = [], 0
    for row in generer_releves(liaisons):
        batch.append(row)
        if len(batch) >= 10000:
            cur.executemany(sql, batch); total += len(batch); batch.clear()
    if batch:
        cur.executemany(sql, batch); total += len(batch)

    conn.commit()
    print(f"[SUCCÈS] WAN_OLTP alimentée : {len(sites)} sites (dont 1 Data Center), {len(liaisons)} liaisons, {total} relevés.")
    conn.close()


if __name__ == "__main__":
    main(dry_run="--dry-run" in sys.argv)
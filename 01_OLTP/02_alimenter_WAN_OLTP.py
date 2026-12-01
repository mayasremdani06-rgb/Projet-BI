import random
from datetime import datetime, timedelta
import pyodbc

SERVER = r"localhost"
DATABASE = "WAN_OLTP"

CONN_STR = (
    "DRIVER={ODBC Driver 18 for SQL Server};"
    f"SERVER={SERVER};DATABASE={DATABASE};"
    "Trusted_Connection=yes;TrustServerCertificate=yes;"
)

def main():
    conn = pyodbc.connect(CONN_STR)
    cur = conn.cursor()
    random.seed(42)

    # Nettoyage en cas de réexécution
    cur.execute("""
        DELETE FROM ReleveTrafic;
        DELETE FROM InterfaceReseau;
        DELETE FROM LiaisonWAN;
        DELETE FROM Routeur;
        DELETE FROM Site;
        DELETE FROM Commune;
        DELETE FROM Wilaya;
        DELETE FROM Region;
    """)

    regions = [(1, "Centre"), (2, "Est"), (3, "Ouest"), (4, "Sud")]
    cur.executemany("INSERT INTO Region VALUES (?, ?)", regions)

    wilayas = [
        (16, "Alger", 1), (15, "Tizi Ouzou", 1), (6, "Bejaia", 1),
        (25, "Constantine", 2), (19, "Setif", 2), (23, "Annaba", 2),
        (31, "Oran", 3), (13, "Tlemcen", 3), (27, "Mostaganem", 3),
        (30, "Ouargla", 4), (47, "Ghardaia", 4), (11, "Tamanrasset", 4)
    ]
    cur.executemany("INSERT INTO Wilaya VALUES (?, ?, ?)", wilayas)

    communes = [(w[0] * 10 + 1, f"Commune Centre {w[1]}", w[0]) for w in wilayas]
    cur.executemany("INSERT INTO Commune VALUES (?, ?, ?)", communes)

    sites = [(1, "DC-ALG-01", "Data Center Principal Alger", "Data Center", 161)]
    for idx, w in enumerate(wilayas, start=2):
        stype = "Siège" if w[0] in (16, 25, 31) else "Agence régionale"
        sites.append((idx, f"AG-{w[1][:3].upper()}-{idx:02d}", f"Site {w[1]}", stype, w[0] * 10 + 1))
    cur.executemany("INSERT INTO Site VALUES (?, ?, ?, ?, ?)", sites)

    routeurs = []
    rid = 1
    for s in sites:
        for k in (1, 2):
            routeurs.append((rid, f"RTR-{s[1]}-{k:02d}", f"10.250.{s[0]}.{k}", "Cisco ISR 4451", s[0]))
            rid += 1
    cur.executemany("INSERT INTO Routeur VALUES (?, ?, ?, ?, ?)", routeurs)

    capacites = [100, 200, 500, 1000]
    types_lnk = ["MPLS", "Fibre", "SD-WAN"]
    liaisons = []
    for i in range(1, 61):
        code = f"LNK-{i:03d}"
        src_site = (i % (len(sites) - 1)) + 2
        cap = random.choice(capacites)
        liaisons.append((i, code, random.choice(types_lnk), cap, "Opérateur partenaire", src_site, 1))
    cur.executemany("INSERT INTO LiaisonWAN VALUES (?, ?, ?, ?, ?, ?, ?)", liaisons)

    interfaces = []
    router_slot = {}
    for l in liaisons:
        router_id = (l[5] - 1) * 2 + (1 if l[0] % 2 == 1 else 2)
        slot = router_slot.get(router_id, 0)
        router_slot[router_id] = slot + 1
        nom_intf = f"Gi0/{slot}/{l[0] % 4}"
        interfaces.append((l[0], nom_intf, l[3], "UP", router_id, l[0]))
    cur.executemany("INSERT INTO InterfaceReseau VALUES (?, ?, ?, ?, ?, ?)", interfaces)
    liaisons_critiques = {3, 4, 12, 16, 17, 25, 28, 33, 45}
    
    curr_dt = datetime(2026, 1, 1, 0, 0, 0)
    end_dt = datetime(2026, 6, 30, 23, 59, 59)
    releve_id = 1
    batch = []

    while curr_dt <= end_dt:
        is_peak = 8 <= curr_dt.hour <= 17
        for l in liaisons:
            cap = l[3]
            if l[0] in liaisons_critiques and is_peak:
                load = random.uniform(0.82, 0.98)
                err = round(random.uniform(1.8, 3.8), 2)
            else:
                load = random.uniform(0.25, 0.72) if is_peak else random.uniform(0.10, 0.35)
                err = round(random.uniform(0.05, 1.5), 2)

            d_in = round(cap * load * random.uniform(0.45, 0.55), 2)
            d_out = round(cap * load * random.uniform(0.45, 0.55), 2)
            o_in = int(d_in * 125_000 * 14400)
            o_out = int(d_out * 125_000 * 14400)

            batch.append((releve_id, curr_dt, d_in, d_out, o_in, o_out, err, l[0]))
            releve_id += 1

        if len(batch) >= 10000:
            cur.executemany("INSERT INTO ReleveTrafic VALUES (?, ?, ?, ?, ?, ?, ?, ?)", batch)
            batch.clear()
        curr_dt += timedelta(hours=4)

    if batch:
        cur.executemany("INSERT INTO ReleveTrafic VALUES (?, ?, ?, ?, ?, ?, ?, ?)", batch)

    conn.commit()
    print(f"[SUCCÈS] WAN_OLTP alimentée : {releve_id - 1} relevés insérés.")
    conn.close()

if __name__ == "__main__":
    main()
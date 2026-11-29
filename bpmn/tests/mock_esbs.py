import json
import re
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


PORT = 8090
RIGHTS = {"IPG-0002": False}
INVOICES = {}
BORDEREAUX = {}
COUNTERS = {"sejour": 0, "facture": 0, "bordereau": 0}
IPG_BY_ASSURANCE = {
    "CN-100001": "IPG-0001",
    "CN-100002": "IPG-0002",
    "ST-300003": "IPG-0003",
    "CN-100004": "IPG-0004",
}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, _format, *_args):
        return

    def read_json(self):
        length = int(self.headers.get("Content-Length", "0"))
        return json.loads(self.rfile.read(length) or b"{}")

    def respond(self, status, value):
        body = json.dumps(value).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        body = self.read_json()
        path = self.path.rstrip("/")

        if path == "/__test/reset":
            ipg = body.get("ipg")
            if ipg not in IPG_BY_ASSURANCE.values():
                self.respond(400, {"error": "Unknown test IPG"})
                return
            RIGHTS[ipg] = False
            self.respond(200, {"ipg": ipg, "rightsReset": True})
            return

        if path == "/esb-soins/droits":
            ipg = IPG_BY_ASSURANCE.get(body.get("numeroAssure"))
            valid = ipg != "IPG-0002" or RIGHTS.get(ipg, False)
            self.respond(200, {
                "droitsValides": valid,
                "motif": None if valid else "Droits expires",
                "accordId": "ACC-TEST" if valid else None,
            })
            return

        if path == "/sejours":
            COUNTERS["sejour"] += 1
            self.respond(201, {
                "sejourId": "SEJ-TEST-%04d" % COUNTERS["sejour"],
                "dateEntree": "2026-12-10",
            })
            return

        if path == "/esb-gestion/factures":
            COUNTERS["facture"] += 1
            facture_id = "FAC-TEST-%04d" % COUNTERS["facture"]
            total = sum(
                Decimal(str(acte["prixUnitaire"])) * int(acte["quantite"])
                for acte in body.get("actes", [])
            )
            total = total.quantize(Decimal("0.001"))
            invoice = {
                "factureId": facture_id,
                "ipg": body["ipg"],
                "sejourId": body["sejourId"],
                "montantTotal": float(total),
                "partOrganisme": float(total * Decimal("0.8")),
                "partPatient": float(total * Decimal("0.2")),
                "aControler": total > Decimal("3000"),
                "anomalie": "Montant superieur a 3000 DT" if total > Decimal("3000") else None,
            }
            INVOICES[facture_id] = invoice
            self.respond(201, invoice)
            return

        if path == "/esb-gestion/bordereaux":
            COUNTERS["bordereau"] += 1
            facture_id = body["factureId"]
            invoice = INVOICES[facture_id]
            bordereau_id = "BRD-TEST-%04d" % COUNTERS["bordereau"]
            bordereau = {
                "bordereauId": bordereau_id,
                "version": 1,
                "factureId": facture_id,
                "ipg": invoice["ipg"],
                "statut": "ENVOYE",
            }
            BORDEREAUX[bordereau_id] = bordereau
            self.respond(201, bordereau)
            return

        match = re.fullmatch(r"/esb-gestion/factures/([^/]+)/encaissement", path)
        if match:
            self.respond(201, {
                "factureId": match.group(1),
                "montantEncaisse": body["montant"],
                "statut": "ENCAISSEE",
            })
            return

        self.respond(404, {"error": "Route not found"})

    def do_PUT(self):
        body = self.read_json()
        path = self.path.rstrip("/")

        match = re.fullmatch(r"/couvertures/(IPG-\d+)", path)
        if match:
            RIGHTS[match.group(1)] = bool(body.get("droitsValides"))
            self.respond(200, {"ipg": match.group(1), "droitsValides": RIGHTS[match.group(1)]})
            return

        match = re.fullmatch(r"/esb-gestion/factures/([^/]+)/controle", path)
        if match:
            self.respond(200, {
                "factureId": match.group(1),
                "decision": body["decision"],
            })
            return

        match = re.fullmatch(r"/esb-gestion/bordereaux/(BRD-TEST-\d+)/correction", path)
        if match and match.group(1) in BORDEREAUX:
            bordereau = BORDEREAUX[match.group(1)]
            bordereau["version"] += 1
            self.respond(200, bordereau)
            return

        self.respond(404, {"error": "Route not found"})


if __name__ == "__main__":
    print("Task 8 mock ESBs listening on http://localhost:%d" % PORT, flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()

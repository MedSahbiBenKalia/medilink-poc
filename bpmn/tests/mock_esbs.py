import json
import os
import re
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


PORT = int(os.environ.get("MOCK_PORT", "8090"))
PATIENTS = {
    "IPG-0001": {"numeroAssure": "CN-100001", "typeCouverture": "CNAM", "assureur": None, "organisme": "CNAM"},
    "IPG-0002": {"numeroAssure": "CN-100002", "typeCouverture": "CNAM", "assureur": None, "organisme": "CNAM"},
    "IPG-0003": {"numeroAssure": "ST-300003", "typeCouverture": "ASSUREUR", "assureur": "STAR", "organisme": "STAR"},
    "IPG-0004": {"numeroAssure": "CN-100004", "typeCouverture": "CNAM", "assureur": None, "organisme": "CNAM"},
}
ESB_RIGHTS = {"CN-100002": False}
COVERAGES = {}
VERIFICATION_CALLS = {}
INVOICES = {}
BORDEREAUX = {}
COUNTERS = {"sejour": 0, "facture": 0, "bordereau": 0}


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
            if ipg not in PATIENTS:
                self.respond(400, {"error": "Unknown test IPG"})
                return
            COVERAGES.pop(ipg, None)
            VERIFICATION_CALLS[ipg] = 0
            self.respond(200, {"ipg": ipg, "rightsReset": True})
            return

        if path == "/couvertures/verification":
            ipg = body.get("ipg")
            patient = PATIENTS.get(ipg)
            if set(body) != {"ipg"} or patient is None:
                self.respond(400, {"error": "Expected a known patient IPG"})
                return
            VERIFICATION_CALLS[ipg] = VERIFICATION_CALLS.get(ipg, 0) + 1
            valid = ESB_RIGHTS.get(patient["numeroAssure"], True)
            coverage = {
                "ipg": ipg,
                "droitsValides": valid,
                "organisme": patient["organisme"],
                "numeroAssure": patient["numeroAssure"],
                "motif": None if valid else "Droits expires",
                "accordId": "ACC-TEST" if valid else None,
            }
            COVERAGES[ipg] = coverage
            self.respond(200, coverage)
            return

        if path == "/sejours":
            COUNTERS["sejour"] += 1
            self.respond(201, {
                "sejourId": "SEJ-TEST-%04d" % COUNTERS["sejour"],
                "dateEntree": "2026-12-10",
            })
            return

        if path == "/dossiersoins/export":
            self.respond(201, {
                "statut": "EXPORTE",
                "fichier": "export-test-%s.csv" % body.get("sejourId", ""),
                "ipg": body.get("ipg"),
                "sejourId": body.get("sejourId"),
            })
            return

        if path == "/esb-gestion/factures":
            patient = PATIENTS.get(body.get("ipg"))
            if (
                patient is None
                or body.get("numeroAssure") != patient["numeroAssure"]
                or body.get("organisme") != patient["organisme"]
            ):
                self.respond(400, {"error": "Invoice payload does not match patient data"})
                return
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

        if path == "/esb-gestion/sage/factures" and body.get("factureId") in INVOICES:
            self.respond(201, {"factureId": body["factureId"], "fichier": "factures.csv"})
            return

        self.respond(404, {"error": "Route not found"})

    def do_PUT(self):
        body = self.read_json()
        path = self.path.rstrip("/")

        match = re.fullmatch(r"/couvertures/(IPG-\d+)", path)
        if match:
            ipg = match.group(1)
            patient = PATIENTS.get(ipg)
            if patient is None:
                self.respond(404, {"error": "Unknown patient IPG"})
                return
            coverage = {
                "ipg": ipg,
                "droitsValides": True,
                "organisme": patient["organisme"],
                "numeroAssure": patient["numeroAssure"],
                "motif": body.get("motif"),
                "accordId": body.get("accordId"),
            }
            COVERAGES[ipg] = coverage
            self.respond(200, coverage)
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

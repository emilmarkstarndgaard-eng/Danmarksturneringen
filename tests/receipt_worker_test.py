import importlib.util
import unittest
from pathlib import Path
from unittest.mock import patch, Mock

spec = importlib.util.spec_from_file_location("worker", Path(__file__).parents[1] / "server/receipt_worker.py")
worker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(worker)

def job(kind="registration"):
    return {"id":"abc", "recipient":"test@example.invalid", "kind":kind, "lease":"lease",
            "snapshot":{"title":"Open Air", "day":"2027-02-07", "venue":"Aarhus",
            "individual_fee":100, "team_fee":100, "payment":"Betaling på stævnedagen",
            "rows":[{"id":"a","person":"A","club":"Test","category":"Herre",
            "individual":True,"mixed":True,"partner":"b","partner_name":"B",
            "partner_club":"Test","external_partner":True}]}}

class ReceiptTests(unittest.TestCase):
    def test_receipt(self):
        msg = worker.create_message(job())
        self.assertIn("100 kr.",msg.get_content())
        self.assertIn("betales kun én gang",msg.get_content())
        self.assertEqual(msg["To"],"test@example.invalid")
        self.assertIsNone(msg.get("Cc"))
    def test_cancellation(self):
        j=job("cancellation")
        j["snapshot"]["rows"]=[]
        self.assertIn("afmeldt",worker.create_message(j).get_content())
    def test_program_receipt(self):
        j=job()
        j["snapshot"].update({"version":2,
          "rows":[{"person":"Testskytte","club":"Test","discipline":"10 m luft","category":"Junior","individual":True,"starts_at":"07.02.2027 09:00","ends_at":"07.02.2027 10:00","slot_label":"Morgen"}],
          "teams":[{"label":"Testhold","discipline":"Mix","size":2,"members":1}],
          "fees":{"items":[{"label":"Testskytte · 10 m luft","amount":50}],"total":50}})
        body=worker.create_message(j).get_content()
        self.assertIn("Samlet pris: 50 kr.",body)
        self.assertIn("afventer medlemmer",body)
        self.assertIn("07.02.2027 09:00",body)
        self.assertNotIn("100 kr.",body)
        j["kind"]="cancellation"
        j["snapshot"]["rows"]=[]
        self.assertIn("afmeldt",worker.create_message(j).get_content())
    def test_header_injection(self):
        j=job()
        j["recipient"]="test@example.invalid\nBcc: other@example.invalid"
        with self.assertRaises(ValueError):
            worker.create_message(j)
    def test_retry(self):
        with patch.object(worker,"rpc",side_effect=[job(),True]) as rpc, patch.object(worker,"connect",side_effect=OSError):
            worker.run({})
            self.assertEqual(rpc.call_args.args[1],"retry")
    def test_sent(self):
        with patch.object(worker,"rpc",side_effect=[job(),True,None]) as rpc, patch.object(worker,"connect",return_value=Mock()) as smtp:
            worker.run({})
            smtp.return_value.send_message.assert_called_once()
            self.assertEqual(rpc.call_args_list[1].args[1],"sent")

if __name__=="__main__":
    unittest.main()

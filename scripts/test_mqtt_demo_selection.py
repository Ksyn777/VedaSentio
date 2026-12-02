"""Offline regression for interactive DEMO input; no Docker, no credentials."""
import unittest
from unittest.mock import Mock, patch
from test_mqtt_device_security import demo_select, demo_claim, HttpStatusError

def reader(*values):
    return Mock(side_effect=values)

def device(identity, profile="door_contact", lifecycle="pending"):
    return {"id":identity,"name":identity,"device_type":profile,
            "lifecycle":lifecycle,"revocation_pending":False}

class DemoSelectionTest(unittest.TestCase):
    def setUp(self):
        self.output=patch("builtins.print")
        self.output.start()
        self.addCleanup(self.output.stop)

    def test_selection_retries_and_refreshes(self):
        load=Mock(side_effect=[[],[device("old")],[device("new")]])
        self.assertEqual(demo_select(load,"home",reader("","invalid","1"))["id"],"new")

    def test_back(self):
        self.assertIsNone(demo_select(lambda:[],"home",reader("B")))

    def test_wrong_format_then_back_to_new_device(self):
        old=device("old")
        new=device("new")
        lists=iter([[old],[old],[device("old",lifecycle="retired"),new],[new],[new]])
        calls=[]
        def http(method,path,body=None,token=None):
            if method=="GET":return next(lists)
            calls.append(path)
            return {"client_id":"test","username":"test","password":"synthetic"}
        pair=demo_claim(http,"synthetic","home","door_contact",reader("1","1"),reader("oops","B","a"*64))
        self.assertEqual(pair[1],"new")
        self.assertEqual(calls,["/api/local/pairing/home/new/claim"])

    def test_refused_claim_retries(self):
        calls=[]
        def http(method,path,body=None,token=None):
            if method=="GET":return [device("one")]
            calls.append(path)
            if len(calls)==1:raise HttpStatusError("POST",200,409)
            return {"client_id":"test","username":"test","password":"synthetic"}
        pair=demo_claim(http,"synthetic","home","door_contact",reader("1","1"),reader("b"*64,"a"*64))
        self.assertEqual(pair[1],"one")
        self.assertEqual(len(calls),2)

    def test_only_matching_pending_not_revoking(self):
        revoked=device("revoking")
        revoked["revocation_pending"]=True
        def http(method,path,body=None,token=None):
            if method=="GET":
                return [device("retired",lifecycle="retired"),device("sos","sos_button"),revoked,device("door")]
            self.assertTrue(path.endswith("/door/claim"))
            return {"client_id":"test","username":"test","password":"synthetic"}
        self.assertEqual(demo_claim(http,"synthetic","home","door_contact",reader("1"),reader("a"*64))[1],"door")

if __name__=="__main__":
    unittest.main()

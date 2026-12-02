"""#74 real broker/native backend/PostgreSQL tests; owned disposable loopback QA."""
import argparse
from datetime import datetime, timedelta, timezone
from itertools import count
import base64
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
import hashlib
import getpass
import ipaddress
import re
import sys
import json
import os
from pathlib import Path
import secrets
import shutil
import socket
import ssl
import subprocess
import tempfile
import time
import urllib.error
import urllib.request
from mqtt_security_test_client import Client,Denied

ROOT=Path(__file__).resolve().parent.parent
IMAGE="eclipse-mosquitto@sha256:38c0da4f2ef84284d47b3b3eeea1cb3bdeabe81ee10caf0cd5c5ff61ee3ea408"

def run(args,*,data=None,env=None,check=True,timeout=90):
    result=subprocess.run([str(a) for a in args],input=data,text=True,encoding="utf-8",
                          capture_output=True,env=env,timeout=timeout)
    if check and result.returncode:raise RuntimeError("Subprocess failed: "+Path(str(args[0])).name)
    return result
def docker(*args,**kwargs):return run(["docker",*args],**kwargs)
def inventory():
    ids=docker("ps","-aq").stdout.split()
    rows=json.loads(docker("inspect",*ids).stdout) if ids else []
    stable=[{"id":r["Id"],"config":r["Config"],"host":r["HostConfig"],
             "mounts":sorted(r["Mounts"],key=lambda m:m["Destination"]),"started":r["State"]["StartedAt"]} for r in rows]
    stable.sort(key=lambda r:r["id"])
    return {r["id"]:hashlib.sha256(json.dumps(r,sort_keys=True).encode()).hexdigest() for r in stable}
def free_port():
    with socket.socket() as s:s.bind(("127.0.0.1",0));return s.getsockname()[1]
def wait_for(check,label,timeout=45):
    until=time.monotonic()+timeout
    while time.monotonic()<until:
        try:
            value=check()
            if value:return value
        except (OSError,urllib.error.URLError,Denied):pass
        time.sleep(.15)
    raise AssertionError("Timeout: "+label)
def expect(ok,label):
    if not ok:raise AssertionError(label)
    print("[MQTT SECURITY QA] PASS "+label,flush=True)
def rejected(action,exceptions,label):
    try:action()
    except exceptions:expect(True,label);return
    raise AssertionError(label+" unexpectedly accepted")

class HttpStatusError(AssertionError):
    """Keep the original fail-closed behavior, but allow explicit UI retries."""
    def __init__(self,method,expected,actual):
        super().__init__(f"HTTP {method} expected {expected}, got {actual}")
        self.status=actual

def demo_select(load,title,read=input):
    """Fresh, server-authorized rows; never trust a typed resource ID."""
    while True:
        rows=load()
        print("[DEMO] "+title,flush=True)
        for index,row in enumerate(rows,1):
            print(f"  {index}. {row['name']} ({row['id']})",flush=True)
        if not rows:
            print("[DEMO] No matching items. Add or refresh in app.",flush=True)
        choice=read("Number / Enter to refresh / B to go back: ").strip()
        if choice.lower()=="b":
            return None
        if not choice:
            continue
        if re.fullmatch(r"[0-9]{1,6}",choice) and 1<=int(choice)<=len(rows):
            return rows[int(choice)-1]
        print("[DEMO] Invalid selection; try again. Server stays running.",flush=True)

def demo_claim(http,token,home,profile,read=input,read_secret=getpass.getpass):
    base="/api/homes/"+home+"/devices"
    def pending():
        return [row for row in http("GET",base,token=token)
                if row["device_type"]==profile and row["lifecycle"]=="pending"
                and not row["revocation_pending"]]
    while True:
        chosen=demo_select(pending,"Select pending "+profile,read)
        if chosen is None:
            return None
        identity=chosen["id"]
        path=base+"/"+identity
        # The owner may retire a device while the menu is open.
        if not any(row["id"]==identity for row in pending()):
            print("[DEMO] Device changed; select again.",flush=True)
            continue
        print("[DEMO] In app generate the code for "+chosen["name"]+". Copy it before switching windows.",flush=True)
        while True:
            secret=read_secret("One-time pairing code (B or Enter = select again): ").strip()
            if not secret or secret.lower()=="b":
                break
            if not re.fullmatch(r"[0-9a-f]{64}",secret):
                print("[DEMO] Expected 64 lowercase hex characters; no claim sent.",flush=True)
                continue
            if not any(row["id"]==identity for row in pending()):
                print("[DEMO] Device no longer pending; select again.",flush=True)
                break
            try:
                cred=http("POST","/api/local/pairing/"+home+"/"+identity+"/claim",
                          {"pairing_secret":secret})
            except HttpStatusError as error:
                if error.status not in (400,409):
                    raise
                print("[DEMO] Claim refused. Check device/code/expiry. Max five wrong codes; do not guess.",flush=True)
                print("[DEMO] Select again or wait for expiry; you may retire and add a replacement in this test home.",flush=True)
                break
            finally:
                del secret
            expect(cred["client_id"]==cred["username"],"claimed "+profile)
            return (profile,identity,path,cred)

def main():
    parser=argparse.ArgumentParser()
    parser.add_argument("--confirm-isolated",action="store_true")
    parser.add_argument("--binary-directory",required=True,type=Path)
    parser.add_argument("--report",type=Path,help="New JSON report file; written only after successful cleanup.")
    mode=parser.add_mutually_exclusive_group()
    mode.add_argument("--lab",action="store_true",help="Interactive disposable research server.")
    mode.add_argument("--lab-smoke",action="store_true",help="Non-interactive loopback startup check.")
    parser.add_argument("--lan-ip",help="Explicit private host IPv4 for MQTT/TLS only.")
    parser.add_argument("--broker-name",help="Local DNS name resolving to --lan-ip.")
    parser.add_argument("--mqtt-port",type=int,help="Preselected free host MQTT/TLS port for LAN firewall.")
    parser.add_argument("--confirm-lan-firewall",action="store_true")
    parser.add_argument("--ca-out",type=Path,help="New public CA file outside the repository.")
    parser.add_argument("--firebase-service-account",type=Path,
                        help="Explicit local test-project service account, outside Git.")
    parser.add_argument("--confirm-real-fcm",action="store_true")
    args=parser.parse_args()
    lab=args.lab or args.lab_smoke
    real_fcm=args.firebase_service_account is not None
    if real_fcm != args.confirm_real_fcm:
        raise RuntimeError("Real FCM requires both explicit credential and consent.")
    if real_fcm:
        if not args.lab or os.name!="nt" or args.lan_ip:
            raise RuntimeError("Real FCM is restricted to interactive Windows loopback lab.")
        account=args.firebase_service_account.resolve()
        if account.is_relative_to(ROOT.resolve()) or not account.is_file():
            raise RuntimeError("Use a local service account outside the repository.")
        try:
            project=json.loads(account.read_text(encoding="utf-8-sig"))
            android=json.loads((ROOT/"mobile/android/app/google-services.json").read_text(encoding="utf-8-sig"))
            expected_project=android["project_info"]["project_id"]
            if (project.get("type")!="service_account" or
                project.get("project_id")!=expected_project or not project.get("private_key") or
                not project.get("client_email")):
                raise ValueError("Invalid service account/project")
        except (OSError,ValueError,KeyError,TypeError):
            raise RuntimeError("Service account must match the configured Android test Firebase project.") from None
        del project
        args.firebase_service_account=account
    if lab and args.report is not None:
        raise RuntimeError("Interactive/startup modes do not produce SOFTWARE E2E reports.")
    if not args.lab and (args.lan_ip or args.broker_name or args.mqtt_port is not None or args.confirm_lan_firewall or args.ca_out):
        raise RuntimeError("LAN/CA options require interactive --lab.")
    if args.lab and (not sys.stdin.isatty() or not sys.stderr.isatty()):
        raise RuntimeError("Interactive lab needs a real terminal.")
    if not args.confirm_isolated:
        raise RuntimeError("Explicit QA confirmation required.")
    if args.ca_out is not None:
        args.ca_out=args.ca_out.resolve()
        if args.ca_out.is_relative_to(ROOT.resolve()) or args.ca_out.exists() or not args.ca_out.parent.is_dir():
            raise RuntimeError("CA output must be a new file outside the repository, in an existing directory.")
    if args.lan_ip:
        lan=ipaddress.IPv4Address(args.lan_ip)
        private=any(lan in ipaddress.IPv4Network(net) for net in
                    ("10.0.0.0/8","172.16.0.0/12","192.168.0.0/16"))
        if not private or not args.confirm_lan_firewall or not args.ca_out or args.mqtt_port is None:
            raise RuntimeError("LAN requires RFC1918 IPv4, fixed MQTT port, explicit firewall confirmation and CA export.")
        if not 1024<=args.mqtt_port<=65535:
            raise RuntimeError("Choose a non-privileged TCP port (1024-65535).")
        if not args.broker_name or len(args.broker_name)>253 or not all(
                re.fullmatch(r"[A-Za-z0-9](?:[A-Za-z0-9-]{0,61}[A-Za-z0-9])?",label)
                for label in args.broker_name.split(".")):
            raise RuntimeError("A valid local DNS broker name is required.")
        if {row[4][0] for row in socket.getaddrinfo(args.broker_name,None,socket.AF_INET)}!={str(lan)}:
            raise RuntimeError("Local DNS name must resolve to the selected host IP.")
        args.lan_ip=str(lan)
        with socket.socket() as check:
            check.bind((args.lan_ip,0))
    elif args.broker_name or args.confirm_lan_firewall or args.mqtt_port is not None:
        raise RuntimeError("Broker name, fixed MQTT port and firewall confirmation require --lan-ip.")
    lab_password=None
    if args.lab:
        lab_password=getpass.getpass("Password for lab@example.invalid (at least 12 characters): ")
        if len(lab_password)<12 or len(lab_password)>128 or any(ord(c)<32 for c in lab_password):
            raise RuntimeError("Invalid lab password.")
    if args.report is not None and (args.report.exists() or not args.report.parent.is_dir()):
        raise RuntimeError("Report must be a new file in an existing directory.")
    if any(os.environ.get(k) for k in ("DOCKER_HOST","DOCKER_TLS_VERIFY","DOCKER_CERT_PATH")):
        raise RuntimeError("Docker endpoint overrides forbidden.")
    endpoint=docker("context","inspect",docker("context","show").stdout.strip(),"--format","{{.Endpoints.docker.Host}}").stdout.strip()
    if not endpoint.startswith("npipe:" if os.name=="nt" else "unix:"):raise RuntimeError("Local Docker required.")
    binary=args.binary_directory.resolve()
    suffix=".exe" if os.name=="nt" else ""
    backend=binary/("vedasentio_backend"+suffix);probe=binary/("vedasentio_mqtt_security_probe"+suffix)
    if not backend.is_file() or not probe.is_file():raise RuntimeError("Build backend and security probe first.")
    openssl=shutil.which("openssl") or r"C:\Program Files\Git\usr\bin\openssl.exe"
    before=inventory();qa_id=secrets.token_hex(6);name="vsqa-"+qa_id;db_name="vs74_"+qa_id
    mqtt_port=args.mqtt_port if args.lan_ip else free_port()
    db_port,api_port=free_port(),free_port()
    while len({db_port,mqtt_port,api_port})!=3:
        db_port,api_port=free_port(),free_port()
    mqtt_publish=["-p",f"127.0.0.1:{mqtt_port}:8883"]
    if args.lan_ip:
        for bind_ip in ("127.0.0.1",args.lan_ip):
            with socket.socket() as check:
                check.bind((bind_ip,mqtt_port))
        mqtt_publish += ["-p",f"{args.lan_ip}:{mqtt_port}:8883"]
    owned=[];network=None;volume=None;process=None;log=None
    scenarios=[]
    print("[MQTT SECURITY QA] ID "+qa_id,flush=True)
    with tempfile.TemporaryDirectory(prefix="vedasentio-74-") as temp:
        folder=Path(temp)
        try:
            ca=folder/"ca.pem";cert=folder/"server.pem";key=folder/"server.key"
            run([openssl,"req","-x509","-newkey","rsa:2048","-nodes","-days","1","-subj","/CN=VedaSentio disposable QA CA","-keyout",folder/"ca.key","-out",ca])
            run([openssl,"req","-newkey","rsa:2048","-nodes","-subj","/CN=127.0.0.1","-keyout",key,"-out",folder/"server.csr"])
            san="IP:127.0.0.1"
            if args.lan_ip:san+=",IP:"+args.lan_ip+",DNS:"+args.broker_name
            (folder/"ext.cnf").write_text("subjectAltName="+san+"\nextendedKeyUsage=serverAuth\n",encoding="ascii")
            run([openssl,"x509","-req","-in",folder/"server.csr","-CA",ca,"-CAkey",folder/"ca.key","-CAcreateserial","-days","1","-extfile",folder/"ext.cnf","-out",cert])
            (folder/"index").write_text("")
            (folder/"serial").write_text("1000")
            (folder/"ca.cnf").write_text("\n".join([
                "[ca]","default_ca=qa","[qa]","database="+(folder/"index").as_posix(),
                "serial="+(folder/"serial").as_posix(),"new_certs_dir="+folder.as_posix(),
                "certificate="+ca.as_posix(),"private_key="+(folder/"ca.key").as_posix(),
                "default_md=sha256","policy=qa_policy","[qa_policy]","commonName=supplied",""]))
            (folder/"expired-ext.cnf").write_text("[server]\nsubjectAltName=IP:127.0.0.1\nextendedKeyUsage=serverAuth\n")
            run([openssl,"ca","-batch","-config",folder/"ca.cnf","-startdate","20200101000000Z","-enddate","20200102000000Z",
                 "-in",folder/"server.csr","-out",folder/"expired.pem","-extensions","server","-extfile",folder/"expired-ext.cnf"])
            run([openssl,"req","-x509","-newkey","rsa:2048","-nodes","-days","1","-subj","/CN=Wrong QA CA",
                 "-keyout",folder/"wrong.key","-out",folder/"wrong.pem"])
            env=dict(os.environ)
            for setting in ["GOOGLE_APPLICATION_CREDENTIALS","VEDASENTIO_QA_MQTT_PLAINTEXT"]:env.pop(setting,None)
            if real_fcm:
                env["GOOGLE_APPLICATION_CREDENTIALS"]=str(args.firebase_service_account)
            env.update({"VEDASENTIO_DB_HOST":"127.0.0.1","VEDASENTIO_DB_PORT":str(db_port),"VEDASENTIO_DB_NAME":db_name,
              "VEDASENTIO_DB_USER":"qa","VEDASENTIO_DB_PASSWORD":secrets.token_hex(32),"VEDASENTIO_MQTT_HOST":"127.0.0.1",
              "VEDASENTIO_MQTT_PORT":str(mqtt_port),"VEDASENTIO_API_PORT":str(api_port),"VEDASENTIO_MQTT_CA_FILE":str(ca),
              "VEDASENTIO_MQTT_USER":"backend","VEDASENTIO_MQTT_PASSWORD":secrets.token_hex(32),
              "VEDASENTIO_MQTT_ADMIN_USER":"admin","VEDASENTIO_MQTT_ADMIN_PASSWORD":secrets.token_hex(32)})
            for setting in ["VEDASENTIO_DATA_ENCRYPTION_KEY_B64","VEDASENTIO_LOOKUP_HMAC_KEY_B64","VEDASENTIO_JWT_SIGNING_KEY_B64"]:
                env[setting]=base64.b64encode(secrets.token_bytes(32)).decode()
            network=docker("network","create","--label","org.vedasentio.qa="+qa_id,name).stdout.strip()
            db=docker("run","-d","--name",name+"-db","--network",name,"--label","org.vedasentio.qa="+qa_id,
              "--label","org.vedasentio.qa.role=db","--tmpfs","/var/lib/postgresql/data","-p",f"127.0.0.1:{db_port}:5432",
              "-e","POSTGRES_PASSWORD","-e","POSTGRES_USER=qa","-e","POSTGRES_DB="+db_name,"postgres:17",
              env=dict(os.environ,POSTGRES_PASSWORD=env["VEDASENTIO_DB_PASSWORD"])).stdout.strip()
            owned.append((db,"db"))
            volume=docker("volume","create","--label","org.vedasentio.qa="+qa_id,name+"-config").stdout.strip()
            broker=docker("run","-d","--name",name+"-mqtt","--network",name,"--user","1883:1883",
              "--label","org.vedasentio.qa="+qa_id,"--label","org.vedasentio.qa.role=mqtt",
              "--mount","type=volume,src="+volume+",dst=/mosquitto/config","--tmpfs","/mosquitto/data:uid=1883,gid=1883,mode=0700",
              *mqtt_publish,"--entrypoint","sh",IMAGE,
              "-c","while [ ! -f /mosquitto/config/ready ]; do sleep 1; done; exec mosquitto -c /mosquitto/config/qa.conf").stdout.strip()
            owned.append((broker,"mqtt"))
            docker("exec","-u","0",broker,"sh","-c","chown 1883:1883 /mosquitto/config; chmod 700 /mosquitto/config")
            def write_broker(filename,data):
                if filename not in {"qa.conf","ca.pem","server.pem","server.key","dynamic-security.json","ready"}:raise ValueError("Unknown fixture")
                docker("exec","-i",broker,"sh","-c","umask 077; cat > /mosquitto/config/"+filename,data=data)
            def acl(kind,topic):return {"acltype":kind,"topic":topic,"allow":True,"priority":0}
            def initial_client(user,password):
                filename="/mosquitto/data/bootstrap-"+user+".json"
                docker("exec",broker,"mosquitto_ctrl","dynsec","init",filename,user,password)
                data=json.loads(docker("exec",broker,"cat",filename).stdout)["clients"][0]
                docker("exec",broker,"rm",filename)
                data["roles"]=[{"rolename":user,"priority":0}]
                return data
            admin=[acl("publishClientSend","$CONTROL/dynamic-security/v1"),acl("subscribeLiteral","$CONTROL/dynamic-security/v1/response"),acl("publishClientReceive","$CONTROL/dynamic-security/v1/response")]
            backend_acl=[acl("subscribeLiteral","vedasentio/+/+/event"),acl("publishClientReceive","vedasentio/+/+/event"),acl("publishClientSend","vedasentio/+/+/receipt")]
            initial={"defaultACLAccess":{"publishClientSend":False,"publishClientReceive":False,"subscribe":False,"unsubscribe":False},
              "clients":[initial_client("admin",env["VEDASENTIO_MQTT_ADMIN_PASSWORD"]),initial_client("backend",env["VEDASENTIO_MQTT_PASSWORD"])],
              "groups":[],"roles":[{"rolename":"admin","acls":admin},{"rolename":"backend","acls":backend_acl}]}
            write_broker("qa.conf","listener 8883\nallow_anonymous false\npersistence false\ncertfile /mosquitto/config/server.pem\nkeyfile /mosquitto/config/server.key\ntls_version tlsv1.2\nplugin /usr/lib/mosquitto_dynamic_security.so\nplugin_opt_config_file /mosquitto/config/dynamic-security.json\nlog_type error\n")
            write_broker("dynamic-security.json",json.dumps(initial))
            for filename in ["ca.pem","server.pem","server.key"]:write_broker(filename,(folder/filename).read_text())
            write_broker("ready","")
            def sql(statement):
                return docker("exec","-i",db,"psql","-X","-U","qa","-d",db_name,"-v","ON_ERROR_STOP=1","-At",data=statement).stdout.strip()
            wait_for(lambda:docker("exec",db,"pg_isready","-U","qa","-d",db_name,check=False).returncode==0,"PostgreSQL")
            for migration in sorted((ROOT/"database").glob("0*_*.sql")):sql(migration.read_text(encoding="utf-8-sig"))
            if lab:
                sql("INSERT INTO homes(id,name) VALUES ('home_001','Stanowisko testowe');")
            else:
                sql((ROOT/"database/dev_seed.sql").read_text(encoding="utf-8-sig"))
            def backend_client():return Client(mqtt_port,ca,"backend",env["VEDASENTIO_MQTT_PASSWORD"],"backend_probe")
            def broker_ready():
                with backend_client():return True
            wait_for(broker_ready,"TLS Mosquitto")
            expect("2.1.2" in docker("exec",broker,"mosquitto","-h").stdout,"Mosquitto 2.1.2 compatibility")
            def native(command,home="",device="",*,ok=True,overrides=None,payload=None):
                child=dict(env);child.update(overrides or {});output=folder/(secrets.token_hex(8)+".json")
                child["VEDASENTIO_SECURITY_TEST_OUTPUT"]=str(output)
                result=run([probe,command]+([home,device] if home else []),env=child,check=False,data=json.dumps(payload) if payload else None)
                if (result.returncode==0)!=ok:raise AssertionError("Native result: "+command)
                value=json.loads(output.read_text()) if output.exists() else None
                output.unlink(missing_ok=True);return value
            native("ping");expect(True,"native Paho verified TLS")
            if args.lan_ip:
                with Client(mqtt_port,ca,"backend",env["VEDASENTIO_MQTT_PASSWORD"],
                            "lab_dns_probe",server_name=args.broker_name):
                    expect(True,"broker certificate verifies local DNS name via loopback")
            for overrides in [{"VEDASENTIO_MQTT_CA_FILE":str(folder/"wrong.pem")},{"VEDASENTIO_MQTT_CA_FILE":""},{"VEDASENTIO_MQTT_HOST":"localhost"}]:
                native("ping",ok=False,overrides=overrides)
            expect(True,"Paho rejects wrong/missing CA and wrong hostname")
            rejected(lambda:Client(mqtt_port,folder/"wrong.pem"),ssl.SSLError,"untrusted server certificate")
            rejected(lambda:Client(mqtt_port,None),ssl.SSLError,"missing trusted CA")
            rejected(lambda:Client(mqtt_port,ca,server_name="wrong.invalid"),ssl.SSLError,"wrong hostname")
            rejected(lambda:Client(mqtt_port,ca),Denied,"anonymous access")
            rejected(lambda:Client(mqtt_port,ca,"backend","wrong"),Denied,"bad password")

            log=open(folder/"backend.log","w+",encoding="utf-8")
            process=subprocess.Popen([str(backend),"--qa-instance="+qa_id],env=env,stdout=log,stderr=log)
            api="http://127.0.0.1:"+str(api_port)
            local_http=urllib.request.build_opener(urllib.request.ProxyHandler({}))
            def http(method,path,body=None,token=None,extra=None,expected=200):
                headers={"Content-Type":"application/json"}
                if token:headers["Authorization"]="Bearer "+token
                headers.update(extra or {})
                request=urllib.request.Request(api+path,data=json.dumps(body).encode() if body is not None else None,headers=headers,method=method)
                try:
                    with local_http.open(request,timeout=45) as response:code=response.status;data=response.read()
                except urllib.error.HTTPError as error:code=error.code;data=error.read()
                if code!=expected:raise HttpStatusError(method,expected,code)
                return json.loads(data) if data else None
            wait_for(lambda:http("GET","/api/health"),"native backend")
            email="lab@example.invalid" if lab else "security@example.invalid"
            user_env=dict(env,VEDASENTIO_NEW_USER_EMAIL=email,VEDASENTIO_NEW_USER_PASSWORD=lab_password or secrets.token_hex(24),
              VEDASENTIO_NEW_USER_FIRST_NAME="Security",VEDASENTIO_NEW_USER_LAST_NAME="QA",VEDASENTIO_NEW_USER_PHONE="+48000000000",
              VEDASENTIO_NEW_USER_HOME_ID="home_001",VEDASENTIO_NEW_USER_ROLE="owner")
            run([binary/("vedasentio_create_dev_user"+suffix)],env=user_env)
            token=http("POST","/api/auth/login",{"email":email,"password":user_env["VEDASENTIO_NEW_USER_PASSWORD"]})["access_token"]
            def post(path,body,expected=201,revision=None):
                raw=secrets.token_hex(16)
                headers={"Idempotency-Key":f"{raw[:8]}-{raw[8:12]}-{raw[12:16]}-{raw[16:20]}-{raw[20:]}"}
                if revision is not None:headers["If-Match"]='"'+str(revision)+'"'
                return http("POST",path,body,token,headers,expected)
            if lab:
                expect(bool(token),"isolated lab owner login")
                if args.ca_out:
                    with args.ca_out.open("xb") as public_ca:
                        public_ca.write(ca.read_bytes())
                if not args.lab_smoke:
                    print("[LAB] Disposable research session; only synthetic test data.",flush=True)
                    print("[LAB] API "+api,flush=True)
                    print("[LAB] MQTT/TLS 127.0.0.1:"+str(mqtt_port),flush=True)
                    if args.lan_ip:
                        print("[LAB] MQTT/TLS LAN "+args.broker_name+":"+str(mqtt_port)+
                              " (host IPv4 "+args.lan_ip+"); external device connection NOT TESTED.",flush=True)
                    print("[LAB] Login: "+email+"; password entered privately.",flush=True)
                    print("[LAB] Public CA: "+str(args.ca_out or ca),flush=True)
                    print("[LAB] FCM "+("EXPLICIT TEST ENABLED" if real_fcm else "DISABLED")+
                          "; no LAN HTTP; data lost on exit.",flush=True)
                    while True:
                        choice=input("Type SOS for single alarm; DEMO for door/SOS/flood UI acceptance; END to end: ").strip().upper()
                        if choice=="END":
                            return
                        if choice=="DEMO" and real_fcm:
                            print("[LAB] Use SOS for real FCM. No DEMO in this mode.",flush=True)
                            continue
                        if choice in ("SOS","DEMO"):
                            break
                        print("[LAB] Invalid command; server stays running.",flush=True)
                else:
                    choice="SOS"
                def run_demo(automatic):
                    # Only this disposable, loopback-owned backend, API and broker.
                    # Manual mode uses the actual devices and codes created by the owner UI.
                    if automatic:
                        demo_home=post("/api/homes",{"name":"Lab DEMO smoke"})["id"]
                    else:
                        print("[DEMO] Create a home and three pending devices in the app: door, SOS, flood.",flush=True)
                        selected=demo_select(lambda:[row for row in http("GET","/api/homes",token=token)
                                                     if row["role"]=="owner"],"Select home")
                        if selected is None:
                            return False
                        demo_home=selected["id"]
                    pairs=[]
                    for profile in ("door_contact","sos_button","flood_sensor"):
                        base_path="/api/homes/"+demo_home+"/devices"
                        if automatic:
                            identity=post(base_path,{"name":"DEMO "+profile,"device_type":profile})["id"]
                            secret=http("POST",base_path+"/"+identity+"/pairing",{},token,expected=201)["pairing_secret"]
                        else:
                            while True:
                                pair=demo_claim(http,token,demo_home,profile)
                                if pair is not None:
                                    pairs.append(pair)
                                    break
                                if not pairs:
                                    return False
                                print("[DEMO] Previous claims retained in memory. Select this profile again.",flush=True)
                            continue
                        path=base_path+"/"+identity
                        row=http("GET",path,token=token)
                        expect(row["device_type"]==profile and row["lifecycle"]=="pending","pending "+profile)
                        cred=http("POST","/api/local/pairing/"+demo_home+"/"+identity+"/claim",{"pairing_secret":secret})
                        del secret
                        expect(cred["client_id"]==cred["username"],"claimed "+profile)
                        pairs.append((profile,identity,path,cred))
                    last_stamp=0
                    def publish(client,identity,kind,value):
                        nonlocal last_stamp
                        # Strict ordering across the synthetic events, including subsecond timestamps.
                        last_stamp=max(time.time_ns()//1000000,last_stamp+1)
                        stamp=datetime.fromtimestamp(last_stamp/1000,timezone.utc).isoformat(timespec="milliseconds").replace("+00:00","Z")
                        payload=json.dumps({"timestamp":stamp,"event_type":kind,"value":value})
                        expect(client.publish("vedasentio/"+demo_home+"/"+identity+"/event",payload)<128,"DEMO TLS "+kind)
                    def alarm_rows():
                        return http("GET","/api/homes/"+demo_home+"/alarms",token=token)
                    def latest(path,kind,value):
                        # /latest returns 404 until the first event reaches PostgreSQL.
                        # Poll the actual history list before checking the exact latest row.
                        identity=path.rsplit("/",1)[-1]
                        rows=http("GET","/api/homes/"+demo_home+"/events",token=token)
                        found=next((x for x in rows if x["device_id"]==identity and
                                    x["event_type"]==kind and x["value"]==value),None)
                        if found is None:
                            return None
                        row=http("GET",path+"/latest",token=token)
                        return row if row["id"]==found["id"] else None
                    with ExitStack() as stack:
                        clients=[stack.enter_context(Client(mqtt_port,ca,c["username"],c["password"],c["client_id"]))
                                 for _,_,_,c in pairs]
                        for client,(_,identity,path,_) in zip(clients,pairs):
                            def ready():
                                publish(client,identity,"heartbeat",True)
                                row=http("GET",path,token=token)
                                return row["lifecycle"]=="active" and row["is_online"]
                            wait_for(ready,"DEMO online "+identity)
                        for client,(_,identity,path,_),kind in zip(clients,pairs,("door_opened","sos_pressed","flood_detected")):
                            publish(client,identity,kind,True)
                            wait_for(lambda:latest(path,kind,True),"DEMO recorded "+kind)
                        sos_id,flood_id=pairs[1][1],pairs[2][1]
                        def find_alarms():
                            rows=alarm_rows()
                            sos=next((x for x in rows if x["device_id"]==sos_id and x["alarm_type"]=="sos" and x["status"] in ("active","acknowledged")),None)
                            flood=next((x for x in rows if x["device_id"]==flood_id and x["alarm_type"]=="flood" and x["status"] in ("active","acknowledged")),None)
                            return (sos,flood) if sos and flood else None
                        sos,flood=wait_for(find_alarms,"simultaneous SOS and flood")
                        expect(sos["severity"]=="critical" and flood["severity"]=="warning","red/amber alarm severity contract")
                        ids={sos["id"],flood["id"]}
                        print("[DEMO] Alarm IDs: SOS "+str(sos["id"])+", flood "+str(flood["id"]),flush=True)
                        if automatic:
                            for identity in ids:
                                http("POST","/api/homes/"+demo_home+"/alarms/"+str(identity)+"/acknowledge",{},token)
                        else:
                            print("[DEMO] Return to dashboard; verify both alarm colors, take screenshot, ACK both in app within 120 seconds.",flush=True)
                        next_heartbeat=time.monotonic()+10
                        def acknowledged():
                            nonlocal next_heartbeat
                            if time.monotonic()>=next_heartbeat:
                                for client,(_,identity,_,_) in zip(clients,pairs):
                                    publish(client,identity,"heartbeat",True)
                                next_heartbeat=time.monotonic()+10
                            rows=alarm_rows()
                            return {x["id"] for x in rows if x["id"] in ids and x["status"]=="acknowledged"}==ids
                        wait_for(acknowledged,"both alarms acknowledged without resolution",timeout=120)
                        for client,(_,identity,path,_),kind in zip(clients,pairs,("door_closed","sos_resolved","flood_cleared")):
                            publish(client,identity,kind,False)
                            wait_for(lambda:latest(path,kind,False),"DEMO recorded "+kind)
                        wait_for(lambda:{x["id"] for x in alarm_rows() if x["id"] in ids and x["status"]=="resolved" and x["resolution_source"]=="sensor"}==ids,"both same alarms resolved")
                        print("[DEMO] Both alarms resolved by sensor. Verify history in app.",flush=True)
                    if automatic:
                        for _,_,path,_ in pairs:
                            row=http("GET",path,token=token)
                            post(path+"/retire",{"reason":"DEMO smoke finished"},202,row["revision"])
                    else:
                        print("[DEMO] Retire all three test devices in app; do not delete the history.",flush=True)
                    wait_for(lambda:all((row:=http("GET",path,token=token))["lifecycle"]=="retired" and not row["revocation_pending"] for _,_,path,_ in pairs),"DEMO retire and confirmed revoke",timeout=120)
                    for _,_,_,cred in pairs:
                        rejected(lambda:Client(mqtt_port,ca,cred["username"],cred["password"],cred["client_id"]),Denied,"DEMO retired credential denied")
                    expect({x["id"] for x in alarm_rows() if x["id"] in ids and x["status"]=="resolved"}==ids,"DEMO history preserved")
                    print("[DEMO] API/TLS/DB scenario PASS; visual UI evidence is separate.",flush=True)
                    return True
                while choice=="DEMO":
                    if run_demo(False):
                        input("Verify activity status, log out, then press Enter to clean up: ")
                        return
                    choice=input("Type SOS, DEMO or END (end session): ").strip().upper()
                    while choice not in ("SOS","DEMO","END"):
                        choice=input("Type SOS, DEMO or END: ").strip().upper()
                    if choice=="END":
                        return
                home="home_001"
                active_tokens=lambda:int(sql("SELECT count(*) FROM mobile_push_tokens WHERE is_active;"))
                if real_fcm:
                    expect(active_tokens()==1 and sql("SELECT count(*) FROM mobile_push_tokens WHERE is_active AND platform='android';")=="1",
                           "exactly one registered Android test recipient")
                    if input("Confirm only your dedicated test phone is registered. Type SEND TEST SOS: ")!="SEND TEST SOS":
                        raise RuntimeError("Real test message not authorized.")
                    expect(active_tokens()==1 and sql("SELECT count(*) FROM mobile_push_tokens WHERE is_active AND platform='android';")=="1",
                           "single Android recipient still registered")
                    expect(sql("SELECT count(*) FROM devices WHERE is_active;")=="0",
                           "fresh FCM lab without other active devices")
                else:
                    expect(active_tokens()==0,"no active push recipients in no-FCM lab")
                device=post("/api/homes/"+home+"/devices",{"name":"SOS TEST (symulator)","device_type":"sos_button"})
                device_id=device["id"]
                dpath="/api/homes/"+home+"/devices/"+device_id
                own_topic="vedasentio/"+home+"/"+device_id+"/event"
                code=http("POST",dpath+"/pairing",{},token,expected=201)["pairing_secret"]
                cred=http("POST","/api/local/pairing/"+home+"/"+device_id+"/claim",{"pairing_secret":code})
                del code
                last_stamp=0
                def send(client,kind,value):
                    nonlocal last_stamp
                    last_stamp=max(time.time_ns()//1000000,last_stamp+1)
                    stamp=datetime.fromtimestamp(last_stamp/1000,timezone.utc).isoformat(timespec="milliseconds").replace("+00:00","Z")
                    expect(client.publish(own_topic,json.dumps({"timestamp":stamp,"event_type":kind,"value":value}))<128,
                           "lab TLS "+kind)
                def alarms_in_lab(status):
                    rows=http("GET","/api/homes/"+home+"/alarms",token=token)
                    return next((row for row in rows if row["device_id"]==device_id and
                                 row["alarm_type"]=="sos" and row["status"]==status),None)
                with Client(mqtt_port,ca,cred["username"],cred["password"],cred["client_id"]) as client:
                    send(client,"heartbeat",True)
                    wait_for(lambda:http("GET",dpath,token=token)["lifecycle"]=="active","lab heartbeat")
                    send(client,"sos_pressed",True)
                    next_heartbeat=time.monotonic()+10
                    def keepalive():
                        nonlocal next_heartbeat
                        if time.monotonic()>=next_heartbeat:
                            send(client,"heartbeat",True)
                            next_heartbeat=time.monotonic()+10
                    def opened():
                        keepalive()
                        return alarms_in_lab("active") or alarms_in_lab("acknowledged")
                    alarm=wait_for(opened,"lab SOS opened")
                    print("[LAB] Alarm ID "+str(alarm["id"])+"; synthetic SOS.",flush=True)
                    if real_fcm:
                        def provider_accepted():
                            keepalive()
                            return "[PUSH] Alarm notification sent to 1 of 1 registered devices." in (folder/"backend.log").read_text(encoding="utf-8")
                        wait_for(provider_accepted,"FCM provider accepted test message",timeout=60)
                        print("[LAB] FCM accepted by provider; phone delivery still requires observation.",flush=True)
                    if args.lab_smoke:
                        http("POST","/api/homes/"+home+"/alarms/"+str(alarm["id"])+"/acknowledge",{},token)
                    else:
                        print("[LAB] On test app open and acknowledge this alarm within 90 seconds.",flush=True)
                    def acknowledged():
                        keepalive()
                        row=alarms_in_lab("acknowledged")
                        return row if row and row["id"]==alarm["id"] else None
                    wait_for(acknowledged,"lab user ACK",timeout=90)
                    send(client,"sos_resolved",False)
                    resolved=wait_for(lambda:alarms_in_lab("resolved"),"lab SOS resolved")
                    expect(resolved["id"]==alarm["id"] and resolved["resolution_source"]=="sensor",
                           "lab ACK then same alarm resolved by sensor")
                post(dpath+"/retire",{"reason":"Lab scenario finished"},202,http("GET",dpath,token=token)["revision"])
                wait_for(lambda:not http("GET",dpath,token=token)["revocation_pending"],"lab revoke")
                if args.lab_smoke:
                    expect(bool(post("/api/homes",{"name":"Lab smoke"})["id"]),"lab owner creates home")
                    run_demo(True)
                    print("[LAB] Loopback startup, SOS and simultaneous alarm DEMO checks completed; cleanup follows.",flush=True)
                    return
                print("[LAB] Verify resolved history in app; then log out normally.",flush=True)
                if real_fcm:
                    wait_for(lambda:active_tokens()==0,"phone logout revokes registered token",timeout=120)
                    print("[LAB] Server confirms no active test push token. Phone receipt/tap must be recorded manually.",flush=True)
                input("Press Enter to end and clean up your session. ")
                if process.poll() is not None:
                    raise RuntimeError("Lab backend exited during the session.")
                return
            homes=[post("/api/homes",{"name":"Security QA "+str(i)})["id"] for i in range(2)]
            def create_device(profile,home=homes[0]):
                return home,post("/api/homes/"+home+"/devices",{"name":"Security QA","device_type":profile})["id"]
            def path(identity):return "/api/homes/"+identity[0]+"/devices/"+identity[1]
            def topic(identity):return "vedasentio/"+identity[0]+"/"+identity[1]+"/event"
            clock=count()
            def event(kind,value=True):
                stamp=(datetime(2026,11,30,12,tzinfo=timezone.utc)+timedelta(seconds=next(clock))).strftime("%Y-%m-%dT%H:%M:%SZ")
                return json.dumps({"timestamp":stamp,"event_type":kind,"value":value})
            def credential(identity,**kwargs):return native("provision",*identity,**kwargs)
            def device_client(c):return Client(mqtt_port,ca,c["username"],c["password"],c["username"])
            def where(identity):return "home_id='"+identity[0]+"' AND device_id='"+identity[1]+"'"
            def stored(identity):return int(sql("SELECT count(*) FROM sensor_events WHERE "+where(identity)+";"))
            def state(identity):return http("GET",path(identity),token=token)
            pair=create_device("door_contact")
            pair_path=path(pair)+"/pairing"
            expect(http("POST",pair_path,{},expected=401) is not None,"pairing requires JWT")
            foreign_env=dict(user_env,VEDASENTIO_NEW_USER_EMAIL="foreign-pair@example.invalid",
                             VEDASENTIO_NEW_USER_PASSWORD=secrets.token_hex(24))
            run([binary/("vedasentio_create_dev_user"+suffix)],env=foreign_env)
            foreign_token=http("POST","/api/auth/login",{"email":foreign_env["VEDASENTIO_NEW_USER_EMAIL"],
                "password":foreign_env["VEDASENTIO_NEW_USER_PASSWORD"]})["access_token"]
            expect(http("POST",pair_path,{},foreign_token,expected=403) is not None,
                   "foreign owner cannot start pairing")
            proof=http("POST",pair_path,{},token,expected=201)["pairing_secret"]
            claim_path="/api/local/pairing/"+pair[0]+"/"+pair[1]+"/claim"
            def claim(code,expected=200):return http("POST",claim_path,{"pairing_secret":code},expected=expected)
            http("POST","/api/local/pairing/"+homes[1]+"/"+pair[1]+"/claim",
                 {"pairing_secret":proof},expected=409)
            claim("0"*64,409)
            pair_credential=claim(proof)
            claim(proof,409)
            expect(pair_credential["username"]==pair_credential["client_id"],"one-time pairing identity")
            with device_client(pair_credential) as paired:
                paired.publish(topic(pair),event("heartbeat"))
                wait_for(lambda:state(pair)["lifecycle"]=="active","paired heartbeat")
                paired.publish(topic(pair),event("door_opened"))
                wait_for(lambda:stored(pair)==1,"paired event")
            expect(True,"owner claim, wrong code, replay, real TLS heartbeat and event")
            expired=create_device("door_contact")
            old=http("POST",path(expired)+"/pairing",{},token,expected=201)["pairing_secret"]
            sql("UPDATE device_pairing_sessions SET expires_at=now()-interval '1 second' WHERE "+where(expired)+";")
            http("POST","/api/local/pairing/"+expired[0]+"/"+expired[1]+"/claim",
                 {"pairing_secret":old},expected=409)
            expect(state(expired)["lifecycle"]=="pending","expired pairing stays pending")
            expect(True,"expired session rejected")
            limited=create_device("door_contact")
            limited_code=http("POST",path(limited)+"/pairing",{},token,expected=201)["pairing_secret"]
            limited_path="/api/local/pairing/"+limited[0]+"/"+limited[1]+"/claim"
            for _ in range(5):
                http("POST",limited_path,{"pairing_secret":"0"*64},expected=409)
            http("POST",limited_path,{"pairing_secret":limited_code},expected=409)
            expect(state(limited)["lifecycle"]=="pending","attempt limit blocks even valid secret")
            competing=create_device("door_contact")
            competing_code=http("POST",path(competing)+"/pairing",{},token,expected=201)["pairing_secret"]
            competing_path="/api/local/pairing/"+competing[0]+"/"+competing[1]+"/claim"
            def compete(_):
                try:
                    http("POST",competing_path,{"pairing_secret":competing_code},expected=200)
                    return True
                except AssertionError as error:
                    if "got 409" in str(error):return False
                    raise
            with ThreadPoolExecutor(max_workers=2) as pool:
                outcomes=list(pool.map(compete,range(2)))
            expect(sorted(outcomes)==[False,True],"concurrent claim has one winner")
            expect(True,"cross-home, five-attempt limit and concurrent replay denied")
            first=create_device("sos_button");second=create_device("door_contact",homes[1])
            with Client(mqtt_port,ca,"admin",env["VEDASENTIO_MQTT_ADMIN_PASSWORD"],"qa_admin_policy") as admin_client:
                expect(admin_client.subscribe("$CONTROL/dynamic-security/v1/response")<128,"private admin response ACL")
                admin_client.control({"command":"setDefaultACLAccess","acls":[{"acltype":"publishClientReceive","allow":True}]})
                native("provision",*first,ok=False)
                admin_client.control({"command":"setDefaultACLAccess","acls":[{"acltype":"publishClientReceive","allow":False}]})
            expect(True,"provisioning refuses insecure broker ACL defaults")
            c=credential(first);other=credential(second)
            expect(c["username"]!=other["username"] and c["password"]!=other["password"],"individual credentials")
            expect(credential(first)==c,"idempotent replay preserves secret")
            with device_client(c) as client:
                expect(client.publish(topic(first),event("sos_pressed"))<128,"own topic publication accepted")
                time.sleep(.5);expect(stored(first)==0,"paired device requires first heartbeat")
                expect(client.publish(topic(first),event("heartbeat"))<128,"authenticated heartbeat")
                wait_for(lambda:state(first)["lifecycle"]=="active","first heartbeat")
                started=time.monotonic()
                opening=json.loads(event("sos_pressed"))
                client.publish(topic(first),json.dumps(opening));wait_for(lambda:stored(first)==1,"stored SOS")
                expect(time.monotonic()-started<5,"healthy ingest completes within 5s QA budget")
                older=(datetime.strptime(opening["timestamp"],"%Y-%m-%dT%H:%M:%SZ")-timedelta(seconds=1)).strftime("%Y-%m-%dT%H:%M:%SZ")
                for stamp in [older,opening["timestamp"]]:
                    stale_clear={"timestamp":stamp,"event_type":"sos_resolved","value":False}
                    native("ingest",ok=False,payload={"topic":topic(first),"payload":stale_clear})
                expect(stored(first)==1 and sql("SELECT count(*) FROM alarms WHERE "+where(first)+" AND status='active';")=="1","delayed or ambiguous clear cannot resolve a newer alarm")
                expect(client.publish(topic(second),event("door_opened"))>=128,"foreign home publication denied")
                expect(client.publish("vedasentio/"+first[0]+"/different_device/event",event("sos_pressed"))>=128,"device impersonation topic denied")
                expect(client.publish("$CONTROL/dynamic-security/v1",'{"commands":[]}')>=128,"device admin command denied")
                expect(client.subscribe("#")>=128,"wildcard subscribe denied")
                expect(client.subscribe("vedasentio/+/+/event")>=128,"event subscribe denied")
                receipt=topic(first).removesuffix("event")+"receipt"
                expect(client.subscribe(receipt)<128,"exact own receipt subscribe allowed")
                expect(client.subscribe(topic(second).removesuffix("event")+"receipt")>=128,"foreign receipt subscribe denied")
                expect(client.publish(receipt,"{}")>=128,"forged receipt denied")
                client.publish(topic(first),event("flood_cleared",False))
                time.sleep(.5);expect(stored(first)==1,"profile mismatch not stored")
            rejected(lambda:Client(mqtt_port,ca,c["username"],c["password"],other["username"]),Denied,"client ID impersonation denied")
            with backend_client() as client:
                expect(client.publish(topic(first),event("sos_resolved",False))>=128,"backend cannot forge device events")
                expect(client.publish("$CONTROL/dynamic-security/v1",'{"commands":[]}')>=128,"backend cannot administer broker")
            pending=create_device("sos_button")
            for identity in [pending,("unknown_home","unknown_device"),("home_001","sos_001")]:
                native("ingest",ok=False,payload={"topic":topic(identity),"payload":json.loads(event("heartbeat"))})
            expect(True,"unknown/pending/legacy ingest denied")
            concurrent_device=create_device("door_contact")
            with ThreadPoolExecutor(max_workers=2) as pool:
                copies=list(pool.map(lambda _:credential(concurrent_device),range(2)))
            expect(copies[0]==copies[1],"concurrent provisioning returns same durable identity")
            uncertain=create_device("sos_button")
            native("provision-fail",*uncertain,ok=False)
            expect(sql("SELECT c.state||':'||d.lifecycle||':'||d.is_active::text FROM devices d JOIN device_mqtt_credentials c ON c.home_id=d.home_id AND c.device_id=d.id WHERE c."+where(uncertain).replace(" AND device_id="," AND c.device_id=")+";")=="pending:pending:false","broker-success/DB-failure does not activate device")
            original=sql("SELECT username||':'||secret_ciphertext FROM device_mqtt_credentials WHERE "+where(uncertain)+";")
            repaired=credential(uncertain)
            expect(original.startswith(repaired["username"]+":") and sql("SELECT username||':'||secret_ciphertext FROM device_mqtt_credentials WHERE "+where(uncertain)+";")==original,"uncertain operation retry preserves encrypted secret")
            outage=create_device("door_contact")
            retry_pair=create_device("door_contact")
            retry_code=http("POST",path(retry_pair)+"/pairing",{},token,expected=201)["pairing_secret"]
            retry_path="/api/local/pairing/"+retry_pair[0]+"/"+retry_pair[1]+"/claim"
            docker("stop","-t","2",broker);native("provision",*outage,ok=False)
            http("POST",retry_path,{"pairing_secret":retry_code},expected=409)
            expect(state(retry_pair)["lifecycle"]=="pending","broker failure keeps pairing retryable")
            expect(sql("SELECT state FROM device_mqtt_credentials WHERE "+where(outage)+";")=="pending","broker outage leaves durable pending")
            docker("start",broker);wait_for(broker_ready,"broker restart");credential(outage)
            http("POST",retry_path,{"pairing_secret":retry_code},expected=200)
            http("POST",retry_path,{"pairing_secret":retry_code},expected=409)
            expect(True,"pairing retry after broker failure consumes secret once")
            expect(True,"retry after real broker outage")
            wait_for(lambda:"Subscription requested:" in (folder/"backend.log").read_text(encoding="utf-8"),"Paho SUBACK request after restart")
            time.sleep(.3)
            with device_client(c) as client:
                client.publish(topic(first),event("heartbeat"));client.publish(topic(first),event("sos_pressed"))
            wait_for(lambda:stored(first)>=2,"Paho reconnect ingest",timeout=45)
            expect(True,"TLS automatic reconnect and resubscription")
            active=device_client(c)
            alarms_before=sql("SELECT count(*) FROM alarms WHERE "+where(first)+" AND status='active';")
            result=post(path(first)+"/retire",{"reason":"QA revoke"},202,state(first)["revision"])
            expect(result["revocation_pending"],"retire reports pending revocation")
            native("reconcile",*first)
            rejected(lambda:active.publish(topic(first),event("sos_resolved",False)),(ConnectionError,OSError,Denied),"active session disconnected")
            active.close();rejected(lambda:device_client(c),Denied,"revoked credential cannot reconnect")
            native("provision",*first,ok=False)
            native("ingest",ok=False,payload={"topic":topic(first),"payload":json.loads(event("sos_resolved",False))})
            expect(sql("SELECT count(*) FROM alarms WHERE "+where(first)+" AND status='active';")==alarms_before and stored(first)>=2,"retire and late clear preserve alarms/history")
            expect(sql("SELECT state||':'||(secret_ciphertext IS NULL)::text FROM device_mqtt_credentials WHERE "+where(first)+";")=="revoked:true","revocation removes recovery secret")
            docker("stop","-t","2",broker)
            post(path(second)+"/retire",{"reason":"QA outage revoke"},202,state(second)["revision"])
            native("reconcile",*second,ok=False)
            expect(state(second)["revocation_pending"],"failed revoke remains visible")
            docker("start",broker);wait_for(broker_ready,"revoke restart");native("reconcile",*second)
            rejected(lambda:device_client(other),Denied,"revoke retry denies old credential")
            expect(not state(second)["revocation_pending"],"revocation confirmed only after broker ACK")

            # Transaction race: a blocked clear must recheck the committed retired row.
            race=create_device("sos_button");rc=credential(race)
            # A broker PUBACK does not confirm the backend has resubscribed after
            # this second restart (clean session). Retry only the idempotent
            # heartbeat until real ingest confirms readiness, before racing clear.
            with device_client(rc) as client:
                def race_ready():
                    client.publish(topic(race),event("heartbeat"))
                    return state(race)["lifecycle"]=="active"
                wait_for(race_ready,"race heartbeat after reconnect")
            with device_client(rc) as client:client.publish(topic(race),event("sos_pressed"))
            wait_for(lambda:stored(race)==1,"race alarm")
            with ThreadPoolExecutor(max_workers=1) as pool:
                future=pool.submit(sql,"BEGIN; UPDATE devices SET is_active=false,lifecycle='retired',revocation_pending=true WHERE home_id='"+race[0]+"' AND id='"+race[1]+"'; SELECT pg_sleep(2); COMMIT;")
                time.sleep(.4)
                native("ingest",ok=False,payload={"topic":topic(race),"payload":json.loads(event("sos_resolved",False))})
                future.result()
            expect(stored(race)==1 and sql("SELECT count(*) FROM alarms WHERE "+where(race)+" AND status='active';")=="1","retire/clear race cannot falsely resolve alarm")
            native("reconcile",*race)
            # #78: one reusable SOFTWARE E2E scenario runner. No direct
            # provisioning or inserted device rows for the demonstration.
            def paired_device(profile,home):
                identity=create_device(profile,home)
                expect(state(identity)["lifecycle"]=="pending","registered "+profile)
                code=http("POST",path(identity)+"/pairing",{},token,expected=201)["pairing_secret"]
                claim_url="/api/local/pairing/"+identity[0]+"/"+identity[1]+"/claim"
                cred=http("POST",claim_url,{"pairing_secret":code})
                http("POST",claim_url,{"pairing_secret":code},expected=409)
                paired_state=state(identity)
                expect(paired_state["lifecycle"]=="paired" and not paired_state["is_online"],
                       "claim before heartbeat "+profile)
                expect(cred["username"]==cred["client_id"],"claim identity "+profile)
                return identity,cred

            def latest_event(identity,kind,value):
                result=http("GET",path(identity)+"/latest",token=token)
                expect(result["home_id"]==identity[0] and result["device_id"]==identity[1]
                       and result["event_type"]==kind and result["value"]==value,
                       "REST latest "+kind)
                expect(type(result["value"]) is type(value),"REST preserves value type "+kind)
                return result["id"]

            def alarm_for(identity,kind,status):
                rows=http("GET","/api/homes/"+identity[0]+"/alarms?limit=500",token=token)
                return next((row for row in rows if row["device_id"]==identity[1]
                             and row["alarm_type"]==kind and row["status"]==status),None)

            def publish_checked(client,identity,kind,value=True):
                expect(client.publish(topic(identity),event(kind,value))<128,
                       "TLS publication "+kind)

            def heartbeat(client,identity):
                def observed():
                    publish_checked(client,identity,"heartbeat")
                    current=state(identity)
                    return current["lifecycle"]=="active" and current["is_online"]
                wait_for(observed,"real heartbeat")

            profiles=[
                ("door_contact","door_opened","door_closed",None),
                ("sos_button","sos_pressed","sos_resolved","sos"),
                ("flood_sensor","flood_detected","flood_cleared","flood"),
                ("smoke_detector","smoke_detected","smoke_cleared","smoke"),
                ("co_detector","co_detected","co_cleared","co"),
                ("gas_detector","gas_detected","gas_cleared","gas"),
                ("pir_sensor","motion_detected","motion_cleared",None),
            ]
            door_identity=None;door_cred=None;door_record=None
            for index,(profile,opened,closed,alarm_kind) in enumerate(profiles):
                identity,cred=paired_device(profile,homes[index%2])
                report={"profile":profile,"home_id":identity[0],"device_id":identity[1],
                        "event_ids":[],"alarm_ids":[],"provenance":"synthetic_software"}
                with device_client(cred) as client:
                    heartbeat(client,identity)
                    publish_checked(client,identity,opened)
                    wait_for(lambda:stored(identity)==1,"profile open")
                    report["event_ids"].append(latest_event(identity,opened,True))
                    if alarm_kind:
                        alarm=wait_for(lambda:alarm_for(identity,alarm_kind,"active"),"alarm open")
                        alarm_id=alarm["id"]
                        expected_severity="warning" if alarm_kind=="flood" else "critical"
                        expect(alarm["severity"]==expected_severity,"alarm severity "+profile)
                        ack_path="/api/homes/"+identity[0]+"/alarms/"+str(alarm_id)+"/acknowledge"
                        http("POST",ack_path,{},foreign_token,expected=403)
                        ack=http("POST",ack_path,{},token)
                        expect(ack["id"]==alarm_id and ack["status"]=="acknowledged",
                               "ACK preserves alarm "+profile)
                        report["alarm_ids"].append(alarm_id)
                    publish_checked(client,identity,closed,False)
                    wait_for(lambda:stored(identity)==2,"profile clear")
                    report["event_ids"].append(latest_event(identity,closed,False))
                    if alarm_kind:
                        resolved=wait_for(lambda:alarm_for(identity,alarm_kind,"resolved"),"alarm resolved")
                        expect(resolved["id"]==alarm_id and resolved["resolution_source"]=="sensor",
                               "sensor clear resolves same alarm "+profile)
                    else:
                        expect(sql("SELECT count(*) FROM alarms WHERE "+where(identity)+
                                   " AND alarm_type<>'device_offline'")=="0",
                               "non-alarm profile "+profile)
                    if profile=="door_contact":
                        expect(client.publish("vedasentio/"+homes[1]+"/"+identity[1]+"/event",
                                              event(opened))>=128,"cross-home topic denied")
                http("GET",path(identity)+"/latest",token=foreign_token,expected=403)
                report["status"]="PASS"
                scenarios.append(report)
                if profile=="door_contact":
                    door_identity,door_cred,door_record=identity,cred,report
                expect(True,"SOFTWARE E2E "+profile)

            for index,(profile,kind,value,invalid) in enumerate([
                ("temperature_sensor","temperature_reading",21.25,101),
                ("humidity_sensor","humidity_reading",56.5,-1),
            ]):
                identity,cred=paired_device(profile,homes[index])
                with device_client(cred) as client:
                    heartbeat(client,identity)
                    publish_checked(client,identity,kind,value)
                    wait_for(lambda:stored(identity)==1,"measurement stored")
                    first_id=latest_event(identity,kind,value)
                    expect(float(sql("SELECT value::text FROM sensor_events WHERE "+where(identity)))==value,
                           "numeric JSONB "+profile)
                    client.publish(topic(identity),event(kind,invalid))
                    client.publish(topic(identity),event(kind,True))
                    client.publish(topic(identity),event("sos_pressed"))
                    publish_checked(client,identity,kind,value+0.25)
                    wait_for(lambda:stored(identity)>=2,"measurement marker")
                    expect(stored(identity)==2,"invalid and wrong-profile values rejected "+profile)
                    second_id=latest_event(identity,kind,value+0.25)
                    expect(sql("SELECT count(*) FROM alarms WHERE "+where(identity)+
                               " AND alarm_type<>'device_offline'")=="0",
                           "no hazard alarm from measurements "+profile)
                http("GET",path(identity)+"/latest",token=foreign_token,expected=403)
                scenarios.append({"profile":profile,"home_id":identity[0],"device_id":identity[1],
                                  "event_ids":[first_id,second_id],"alarm_ids":[],
                                  "provenance":"synthetic_software","status":"PASS"})

            # Real timeout from the last door event; no SQL backdating or
            # reduced timeout. Other scenarios execute while the door is offline.
            offline=wait_for(lambda:alarm_for(door_identity,"device_offline","active"),
                             "actual 2 minute heartbeat timeout",timeout=150)
            expect(not state(door_identity)["is_online"],"device offline after actual timeout")
            with device_client(door_cred) as client:
                heartbeat(client,door_identity)
                recovered=wait_for(lambda:alarm_for(door_identity,"device_offline","resolved"),
                                   "actual heartbeat recovery")
                expect(recovered["id"]==offline["id"],"same offline alarm recovered")
                publish_checked(client,door_identity,"door_opened")
                wait_for(lambda:stored(door_identity)==3,"reconnected door event")
                door_record["event_ids"].append(latest_event(door_identity,"door_opened",True))
            door_record["alarm_ids"].append(offline["id"])
            door_record["offline_reconnect"]="PASS"
            post(path(door_identity)+"/retire",{"reason":"Software QA"},202,state(door_identity)["revision"])
            wait_for(lambda:not state(door_identity)["revocation_pending"],"claim device revoke")
            rejected(lambda:device_client(door_cred),Denied,"retired claimed identity cannot connect")
            expect(state(door_identity)["lifecycle"]=="retired" and stored(door_identity)==3,
                   "retired claim history retained")
            door_record["revoke"]="PASS"
            expect(len(scenarios)==9 and len({row["home_id"] for row in scenarios})==2,
                   "all nine claimed profiles in two homes")
            write_broker("server.pem",(folder/"expired.pem").read_text())
            docker("restart","-t","2",broker);time.sleep(1)
            native("ping",ok=False)
            try:
                Client(mqtt_port,ca)
                raise AssertionError("Expired certificate accepted.")
            except ssl.SSLCertVerificationError as error:
                expect(error.verify_code==10,"expired certificate rejected specifically for validity")
            write_broker("server.pem",cert.read_text())
            docker("restart","-t","2",broker);wait_for(broker_ready,"restored certificate")
            process.terminate();process.wait(timeout=10);process=None
            log.flush();log.seek(0);log_text=log.read()
            expect(all(secret not in log_text for secret in [c["password"],other["password"],
                pair_credential["password"],proof,env["VEDASENTIO_MQTT_ADMIN_PASSWORD"],
                env["VEDASENTIO_DB_PASSWORD"]]),"no secrets in backend log")
            expect('"event_type"' not in log_text and "Payload:" not in log_text,"no raw untrusted payload logging")
            print("[MQTT SECURITY QA] ALL SECURITY CHECKS PASS",flush=True)
        finally:
            if process is not None:process.terminate();process.wait(timeout=10)
            if log is not None:log.close()
            for container,role in reversed(owned):
                info=json.loads(docker("inspect",container).stdout)[0]
                if info["Id"]!=container or info["Name"]!="/"+name+"-"+role or info["Config"]["Labels"].get("org.vedasentio.qa")!=qa_id:
                    raise RuntimeError("Ownership mismatch; cleanup refused.")
                docker("rm","-f",container)
            if volume:
                info=json.loads(docker("volume","inspect",volume).stdout)[0]
                if info["Name"]!=name+"-config" or info["Labels"].get("org.vedasentio.qa")!=qa_id:raise RuntimeError("Volume ownership mismatch.")
                docker("volume","rm",volume)
            if network:
                info=json.loads(docker("network","inspect",network).stdout)[0]
                if info["Name"]!=name or info["Labels"].get("org.vedasentio.qa")!=qa_id:raise RuntimeError("Network ownership mismatch.")
                docker("network","rm",network)
            after=inventory()
            if after!=before:
                print("[MQTT SECURITY QA] Inventory mismatch: added="+str(len(after.keys()-before.keys()))+
                      " removed="+str(len(before.keys()-after.keys()))+
                      " changed="+str(sum(before[key]!=after[key] for key in before.keys()&after.keys())),flush=True)
            expect(after==before,"existing Docker configuration and start times unchanged")
    report={"qa_id":qa_id,"result":"PASS","provenance":"SOFTWARE E2E",
            "physical_esp32":"NOT RUN","fcm":"NOT RUN","docker_container_inventory":"UNCHANGED",
            "scenarios":scenarios}
    if args.report is not None:
        with args.report.open("x",encoding="utf-8") as output:
            json.dump(report,output,indent=2)
            output.write("\n")
    print("[SOFTWARE E2E] "+json.dumps(report,ensure_ascii=True),flush=True)

if __name__=="__main__":
    main()

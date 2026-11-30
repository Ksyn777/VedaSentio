"""QA-only MQTT v5 client: actual CONNACK/PUBACK/SUBACK reasons, verified TLS."""
import socket
import ssl
import struct

class Denied(Exception):
    pass

def text(value):
    data=value.encode()
    return struct.pack("!H",len(data))+data

def variable(value):
    data=bytearray()
    while True:
        digit=value%128;value//=128
        data.append(digit|(128 if value else 0))
        if not value:return bytes(data)

class Client:
    def __init__(self,port,ca,username=None,password=None,client_id="qa",server_name="127.0.0.1"):
        self.socket=None
        context=ssl.create_default_context(cafile=str(ca) if ca else None)
        context.minimum_version=ssl.TLSVersion.TLSv1_2
        raw=socket.create_connection(("127.0.0.1",port),timeout=5)
        try:
            self.socket=context.wrap_socket(raw,server_hostname=server_name)
            flags=2|(0xC0 if username is not None else 0)
            body=text("MQTT")+bytes([5,flags])+b"\x00\x14\x00"+text(client_id)
            if username is not None:body+=text(username)+text(password or "")
            self.send(0x10,body)
            kind,data=self.read()
            if kind!=0x20 or data[1]!=0:raise Denied("CONNACK denied")
        except BaseException:
            raw.close();self.close();raise
    def send(self,kind,body):
        self.socket.sendall(bytes([kind])+variable(len(body))+body)
    def exact(self,size):
        data=b""
        while len(data)<size:
            part=self.socket.recv(size-len(data))
            if not part:raise ConnectionError("MQTT session closed")
            data+=part
        return data
    def read(self):
        kind=self.exact(1)[0];length=0;multiplier=1
        for _ in range(4):
            digit=self.exact(1)[0];length+=(digit&127)*multiplier
            if not digit&128:return kind,self.exact(length)
            multiplier*=128
        raise ValueError("Invalid packet length")
    def publish(self,topic,payload):
        self.send(0x32,text(topic)+b"\x00\x01\x00"+payload.encode())
        kind,data=self.read()
        if kind!=0x40 or data[:2]!=b"\x00\x01":raise Denied("No matching PUBACK")
        return data[2] if len(data)>2 else 0
    def subscribe(self,topic):
        self.send(0x82,b"\x00\x02\x00"+text(topic)+b"\x01")
        kind,data=self.read()
        if kind!=0x90 or data[:2]!=b"\x00\x02":raise Denied("No matching SUBACK")
        return data[3]
    def close(self):
        if self.socket:self.socket.close();self.socket=None
    def __enter__(self):return self
    def __exit__(self,*_):self.close()

    def control(self,command):
        import json
        self.send(0x32,text("$CONTROL/dynamic-security/v1")+bytes([0,3,0])+json.dumps({"commands":[command]}).encode())
        while True:
            kind,data=self.read()
            if kind>>4!=3:continue
            length=int.from_bytes(data[:2],"big");pos=2+length
            if kind&6:
                packet_id=data[pos:pos+2];pos+=2
                self.send(0x40,packet_id)
            # Mosquitto's control reply has no MQTT v5 properties.
            if data[pos]!=0:raise ValueError("Unexpected control reply properties")
            return json.loads(data[pos+1:])["responses"][0]

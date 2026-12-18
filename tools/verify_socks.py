# Four local Windows executables, authenticated SOCKS5 UDP and a synthetic DNS reply.
import hashlib, json, os, secrets, socket, struct, subprocess, tempfile, time
from pathlib import Path

ROOT = Path(os.environ.get('VYNBOX_CACHE',r'D:\tmp\islet-build-1218'))
HOST = '127.0.0.1'
EXES = {
    'mihomo': ('mihomo-windows-amd64-compatible.exe','c9fd94ddd922bbf0151d046f3b3db4f4be02da9f8bfc32cf288acde0cd507f27'),
    'smart': ('smart-probe/mihomo-windows-amd64-v2-go125.exe','25a9078b1fb792c37885ecae1641f04eca6d77a5ea5beba1aabdfa7f97fdc29c'),
    'sing-box': ('phase4-probes/sing-box/sing-box-1.14.9-windows-amd64/sing-box.exe','3b05bed4dcbfcaf2cea3de786486d8bcc0354582b104a31db67c3a7c27ff9b2c'),
    'xray': ('phase4-probes/xray/xray.exe','1ca7a2cf61ba2c5d20b21a80d405b57933939751081cb289f07bd8ddf7cc3185'),
}

def config(kind, port, key):
    if kind == 'sing-box':
        return dict(inbounds=[dict(type='socks',tag='mixed-in',listen=HOST,listen_port=port,
                                   users=[dict(username='vyn',password=key)])],
                    outbounds=[dict(type='direct',tag='direct')])
    if kind == 'xray':
        return dict(inbounds=[dict(protocol='socks',tag='socks-in',listen=HOST,port=port,
                                   settings=dict(auth='password',udp=True,accounts=[{'user':'vyn','pass':key}]))],
                    outbounds=[dict(protocol='freedom',tag='direct')])
    return {'socks-port':port,'allow-lan':False,'authentication':['vyn:'+key],'rules':['MATCH,DIRECT']}

def probe(port,key):
    query=bytes.fromhex('cafe01000001000000000000')+b'\x07example\x07invalid\x00\x00\x01\x00\x01'
    with socket.create_connection((HOST,port),3) as conn, socket.socket(type=socket.SOCK_DGRAM) as dns, socket.socket(type=socket.SOCK_DGRAM) as udp:
        dns.bind((HOST,0))
        dns.settimeout(3)
        udp.settimeout(3)
        with conn.makefile('rb') as stream:
            conn.sendall(b'\x05\x01\x02')
            assert stream.read(2)==b'\x05\x02'
            conn.sendall(b'\x01\x03vyn'+bytes([len(key)])+key.encode())
            assert stream.read(2)==b'\x01\x00'
            conn.sendall(b'\x05\x03\x00\x01'+bytes(6))
            reply=stream.read(4)
            assert reply[:2]==b'\x05\x00'
            stream.read(4 if reply[3]==1 else 16)
            relay=struct.unpack('!H',stream.read(2))[0]
            udp.sendto(bytes(3)+b'\x01'+socket.inet_aton(HOST)+struct.pack('!H',dns.getsockname()[1])+query,(HOST,relay))
            message,addr=dns.recvfrom(512)
            assert message==query
            response=message[:2]+bytes.fromhex('81800001000100000000')+message[12:]+bytes.fromhex('c00c000100010000001e0004c0000201')
            dns.sendto(response,addr)
            assert udp.recv(1024).endswith(response)

def test(kind,path,digest):
    exe=ROOT/path
    assert hashlib.sha256(exe.read_bytes()).hexdigest()==digest
    with tempfile.TemporaryDirectory(dir=ROOT) as folder:
        with socket.socket() as listener:
            listener.bind((HOST,0))
            port=listener.getsockname()[1]
        key=secrets.token_hex(18)
        file=Path(folder)/'config.json'
        file.write_text(json.dumps(config(kind,port,key)))
        args=['run','-c',str(file)] if kind in ('xray','sing-box') else ['-d',folder,'-f',str(file)]
        check=['check','-c',str(file)] if kind=='sing-box' else ['run','-test','-c',str(file)]
        if kind in ('smart','mihomo'):
            check=['-t']+args
        subprocess.run([exe,*check],check=True,cwd=folder,timeout=12,stdout=subprocess.DEVNULL)
        for _ in range(2):
            proc=subprocess.Popen([exe,*args],cwd=folder,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
            try:
                for attempt in range(8):
                    try:
                        probe(port,key)
                        break
                    except ConnectionRefusedError:
                        if attempt==7: raise
                        time.sleep(.15)
            finally:
                proc.terminate()
                proc.wait(5)
        print(kind,'PASS auth + UDP DNS fixture + restart')

if __name__=='__main__':
    for name, spec in EXES.items():
        test(name,*spec)

(() => {
  const $ = (id) => document.getElementById(id);
  const SERVICE = 'b4e10001-7a3c-4f2e-9b1d-6e5f4a3c2b10';
  const CHALLENGE = 'b4e10002-7a3c-4f2e-9b1d-6e5f4a3c2b10';
  const COMMAND = 'b4e10003-7a3c-4f2e-9b1d-6e5f4a3c2b10';
  const STATUS = 'b4e10004-7a3c-4f2e-9b1d-6e5f4a3c2b10';
  const CREDENTIAL_KEY = 'gate-monitor.webauthn-credential';
  const LOCAL_AUTH_BYPASS = ['localhost', '127.0.0.1'].includes(location.hostname)
    && new URLSearchParams(location.search).get('devAuthBypass') === '1';
  const enc = new TextEncoder();
  const fromB64 = (value) => Uint8Array.from(atob(value.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0));
  const toB64 = (bytes) => btoa(String.fromCharCode(...new Uint8Array(bytes))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '');
  let device, server, challengeChar, commandChar, statusChar, gateConnected = false;
  let mqttSocket, mqttPacketId = 1, mqttNonce = null, mqttChallengeWaiter = null, mqttPingTimer;
  let latestStatus = {locked:1,latch:0,door:0,alarm:0,wifi:0,mqtt:0,evt:'READY'};
  let statusTimer = null;

  function notice(message) {
    const box = $('notice'); box.textContent = message; box.classList.add('show');
    window.setTimeout(() => box.classList.remove('show'), 6000);
  }
  function renderStatus(status) {
    latestStatus = {...latestStatus, ...status};
    $('gate-lock-state').textContent = latestStatus.latch ? 'GIỮ MỞ' : latestStatus.locked ? 'ĐANG KHÓA' : 'ĐÃ MỞ KHÓA';
    $('gate-lock-state').style.color = latestStatus.locked ? '#ff8e9d' : '#67edb5';
    $('gate-door-state').textContent = latestStatus.alarm ? 'MỞ QUÁ LÂU!' : latestStatus.door ? 'ĐANG MỞ' : 'ĐÃ ĐÓNG';
    $('gate-door-state').style.color = latestStatus.alarm ? '#ffc857' : '';
    $('gate-wifi-state').textContent = latestStatus.wifi ? (latestStatus.ip || 'Online') : 'Offline';
    $('gate-ble-rssi').textContent = Number(latestStatus.bleRssi) > -127 ? `${latestStatus.bleRssi} dBm` : '—';
    $('gate-mqtt-state').textContent = latestStatus.mqtt ? 'Online' : 'Offline';
    $('gate-last-event').textContent = latestStatus.evt || 'READY';
  }
  function setConnected(value, label='') {
    gateConnected = value;
    $('transport-status').textContent = value ? (label || 'Đã kết nối') : 'Chưa kết nối';
    $('transport-status').className = `badge ${value ? 'ok' : ''}`;
    $('connect-gate').hidden = value;
    $('disconnect-gate').hidden = !value;
    $('transport').disabled = value;
    const pinLength=$('device-pin').value.length;
    document.querySelectorAll('[data-command]').forEach(button => button.disabled = !value || pinLength<4 || pinLength>16);
  }
  function bytesToHex(bytes) { return [...new Uint8Array(bytes)].map(b => b.toString(16).padStart(2,'0')).join(''); }
  function hexToBytes(hex) {
    if (!hex || hex.length % 2 || !/^[\da-f]+$/i.test(hex)) throw new Error('Nonce không hợp lệ.');
    return Uint8Array.from(hex.match(/../g), pair => parseInt(pair,16));
  }
  function decodeStatus(bytes) {
    const parsed = JSON.parse(new TextDecoder().decode(bytes));
    renderStatus(parsed);
  }
  async function connectBle() {
    if (!navigator.bluetooth) throw new Error('Trình duyệt này chưa hỗ trợ BLE Web Bluetooth. Hãy dùng Chrome hoặc Edge.');
    device = await navigator.bluetooth.requestDevice({filters:[{services:[SERVICE]}],optionalServices:[SERVICE]});
    device.addEventListener('gattserverdisconnected', () => { setConnected(false); server = null; });
    server = await device.gatt.connect();
    const service = await server.getPrimaryService(SERVICE);
    challengeChar = await service.getCharacteristic(CHALLENGE);
    commandChar = await service.getCharacteristic(COMMAND);
    statusChar = await service.getCharacteristic(STATUS);
    await statusChar.startNotifications();
    statusChar.addEventListener('characteristicvaluechanged', e => decodeStatus(e.target.value));
    decodeStatus(await statusChar.readValue());
    setConnected(true, `BLE · ${device.name || 'ESP32'}`);
  }
  function lanBase() {
    let host = $('lan-host').value.trim().replace(/^https?:\/\//i,'').replace(/\/$/,'');
    if (!host) throw new Error('Nhập IP hoặc hostname của ESP32.');
    return `http://${host}`;
  }
  async function connectLan() {
    const response = await fetch(`${lanBase()}/api/status`, {cache:'no-store', signal:AbortSignal.timeout(5000)});
    if (!response.ok) throw new Error(`ESP32 trả về HTTP ${response.status}.`);
    renderStatus(await response.json());
    setConnected(true, 'Wi-Fi LAN');
    clearInterval(statusTimer);
    statusTimer = setInterval(async () => {
      try { const r = await fetch(`${lanBase()}/api/status`, {cache:'no-store',signal:AbortSignal.timeout(4000)}); if(r.ok)renderStatus(await r.json()); }
      catch (_) { setConnected(false); clearInterval(statusTimer); notice('Mất kết nối Wi-Fi LAN tới ESP32.'); }
    }, 2500);
  }
  function mqttString(value) { const b=enc.encode(value); return Uint8Array.from([b.length>>8,b.length&255,...b]); }
  function mqttVarInt(n) { const a=[]; do { let d=n%128; n=Math.floor(n/128); if(n>0)d|=128; a.push(d); } while(n>0); return a; }
  function mqttPacket(type, body) { return Uint8Array.from([(type<<4)|(type===8?2:0),...mqttVarInt(body.length),...body]); }
  function mqttPublish(topic,payload) { if(!mqttSocket||mqttSocket.readyState!==WebSocket.OPEN)throw new Error('MQTT WebSocket chưa kết nối.'); const t=mqttString(topic),p=enc.encode(payload); mqttSocket.send(mqttPacket(3,[...t,...p])); }
  async function connectMqtt() {
    const url=$('mqtt-ws').value.trim(); if(!url)throw new Error('Nhập URL WebSocket MQTT (ws:// hoặc wss://); broker firmware hiện vẫn dùng TCP riêng.');
    const parsed=new URL(url); if(!['ws:','wss:'].includes(parsed.protocol))throw new Error('URL MQTT cần dùng ws:// hoặc wss://.');
    const prefix=$('mqtt-prefix').value.trim()||'motogate/esp32-gate';
    mqttSocket=new WebSocket(url,['mqtt']); mqttSocket.binaryType='arraybuffer';
    await new Promise((resolve,reject)=>{
      const timeout=setTimeout(()=>reject(new Error('Hết thời gian kết nối WebSocket MQTT.')),7000);
      mqttSocket.onopen=()=>{ const user=$('mqtt-user').value,pass=$('mqtt-pass').value;let flags=2|(user?128:0)|(pass?64:0);const clientId=`gate-web-${crypto.randomUUID().slice(0,8)}`;const body=[...mqttString('MQTT'),4,flags,0,45,...mqttString(clientId),...(user?[...mqttString(user)]:[]),...(pass?[...mqttString(pass)]:[])];mqttSocket.send(mqttPacket(1,body)); };
      mqttSocket.onerror=()=>{clearTimeout(timeout);reject(new Error('Không mở được WebSocket MQTT.'));};
      mqttSocket.onmessage=e=>{for(const packet of parseMqttPackets(new Uint8Array(e.data))){const type=packet.header>>4,body=packet.body;if(type===2){clearTimeout(timeout);if(body[1]!==0){reject(new Error(`Broker từ chối MQTT (${body[1]}).`));return;}mqttSocket.send(mqttPacket(8,[0,++mqttPacketId,...mqttString(`${prefix}/challenge`),0,...mqttString(`${prefix}/status`),0]));mqttPublish(`${prefix}/req`,'CHALLENGE');resolve();}else if(type===3){const size=(body[0]<<8)|body[1];const topic=new TextDecoder().decode(body.slice(2,2+size));const payload=new TextDecoder().decode(body.slice(2+size));if(topic===`${prefix}/challenge`){mqttNonce=payload;if(mqttChallengeWaiter){mqttChallengeWaiter(mqttNonce);mqttChallengeWaiter=null;}}else if(topic===`${prefix}/status`){try{renderStatus(JSON.parse(payload));}catch(_){}}}}};
    });
    mqttPingTimer=setInterval(()=>{if(mqttSocket?.readyState===WebSocket.OPEN)mqttSocket.send(Uint8Array.from([0xc0,0]));},25000);
    setConnected(true,'MQTT · WebSocket');
    mqttSocket.onclose=()=>{clearInterval(mqttPingTimer);setConnected(false);};
  }
  function parseMqttPackets(data) { const out=[]; for(let i=0;i<data.length;){const head=data[i++];let multiplier=1,len=0,b;do{b=data[i++];len+=(b&127)*multiplier;multiplier*=128;}while((b&128)&&i<data.length);const end=i+len;if(end>data.length)break;out.push({header:head,body:data.slice(i,end)});i=end;}return out; }
  async function disconnectGate() {
    clearInterval(statusTimer); statusTimer=null; clearInterval(mqttPingTimer); mqttPingTimer=null;
    if(device?.gatt?.connected)device.gatt.disconnect();
    if(mqttSocket){mqttSocket.onclose=null;mqttSocket.close();mqttSocket=null;}
    server=null;challengeChar=null;commandChar=null;statusChar=null;setConnected(false);
  }
  async function getNonce() {
    if($('transport').value==='ble')return new Uint8Array(await challengeChar.readValue().then(v=>v.buffer));
    if($('transport').value==='lan'){const r=await fetch(`${lanBase()}/api/challenge`,{cache:'no-store',signal:AbortSignal.timeout(5000)});if(!r.ok)throw new Error('Không lấy được challenge từ ESP32.');return hexToBytes((await r.json()).nonce);}
    mqttNonce=null;mqttPublish(`${$('mqtt-prefix').value.trim()||'motogate/esp32-gate'}/req`,'CHALLENGE');return await new Promise((resolve,reject)=>{mqttChallengeWaiter=resolve;setTimeout(()=>{if(mqttChallengeWaiter){mqttChallengeWaiter=null;reject(new Error('Hết hạn challenge MQTT.'));}},5000);});
  }
  async function requirePlatformAuth() {
    if (LOCAL_AUTH_BYPASS) return;
    if(!window.PublicKeyCredential||!navigator.credentials)throw new Error('Trình duyệt không hỗ trợ xác thực WebAuthn trên thiết bị.');
    const saved=localStorage.getItem(CREDENTIAL_KEY); let credentialId=saved;
    if(!credentialId){
      const available=await PublicKeyCredential.isUserVerifyingPlatformAuthenticatorAvailable();
      if(!available)throw new Error('Thiết bị không có bộ xác thực nền tảng hỗ trợ WebAuthn.');
      const created=await navigator.credentials.create({publicKey:{challenge:crypto.getRandomValues(new Uint8Array(32)),rp:{name:'ESP32 Gate Smartlock',id:location.hostname},user:{id:crypto.getRandomValues(new Uint8Array(16)),name:'gate-user',displayName:'Gate user'},pubKeyCredParams:[{type:'public-key',alg:-7},{type:'public-key',alg:-257}],authenticatorSelection:{authenticatorAttachment:'platform',residentKey:'preferred',userVerification:'required'},timeout:60000,attestation:'none'}});
      if(!created)throw new Error('Đăng ký xác thực đã bị hủy.'); credentialId=toB64(created.rawId);localStorage.setItem(CREDENTIAL_KEY,credentialId);$('auth-status').textContent='Đã đăng ký trên thiết bị này';
    }
    const id=fromB64(credentialId);
    const assertion=await navigator.credentials.get({publicKey:{challenge:crypto.getRandomValues(new Uint8Array(32)),rpId:location.hostname,allowCredentials:[{type:'public-key',id}],userVerification:'required',timeout:60000}});
    if(!assertion)throw new Error('Xác thực đã bị hủy.');
  }
  async function sendCommand(command,extra=[]) {
    if(!gateConnected)throw new Error('Hãy kết nối ESP32 trước.');
    const pin=$('device-pin').value;if(pin.length<4||pin.length>16)throw new Error('PIN ESP32 cần dài 4–16 ký tự.');
    await requirePlatformAuth();
    const nonce=await getNonce(), payload=Uint8Array.from([command,...extra]);
    const key=await crypto.subtle.importKey('raw',enc.encode(pin),{name:'HMAC',hash:'SHA-256'},false,['sign']);
    const data=Uint8Array.from([...nonce,...payload]);const mac=new Uint8Array(await crypto.subtle.sign('HMAC',key,data));const packet=Uint8Array.from([...mac,...payload]);
    const transport=$('transport').value;
    if(transport==='ble')await commandChar.writeValueWithResponse(packet);
    else if(transport==='lan'){const r=await fetch(`${lanBase()}/api/command`,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({packet:bytesToHex(packet)}),signal:AbortSignal.timeout(7000)});const data=await r.json();if(data.status)renderStatus(data.status);if(!r.ok||!data.ok)throw new Error(`ESP32 từ chối lệnh (${r.status}).`);}
    else mqttPublish(`${$('mqtt-prefix').value.trim()||'motogate/esp32-gate'}/cmd`,bytesToHex(packet));
  }
  function utf8(value){return [...enc.encode(value)];}
  function bytes(value){return new Uint8Array(value);}
  async function action(name) {
    try {
      if(name==='unlock')await sendCommand(1);
      else if(name==='lock')await sendCommand(2);
      else if(name==='hold')await sendCommand(3);
      else if(name==='aux')await sendCommand(4);
      else if(name==='ping')await sendCommand(5);
      else if(name==='save-hold'){const seconds=Number($('hold-seconds').value);if(!Number.isInteger(seconds)||seconds<1||seconds>30)throw new Error('Thời gian cần từ 1 đến 30 giây.');await sendCommand(6,[seconds>>8&255,seconds&255]);}
      else if(name==='change-pin'){const pin=$('new-pin').value;if(pin.length<4||pin.length>16)throw new Error('PIN mới cần dài 4–16 ký tự.');await sendCommand(7,utf8(pin));$('device-pin').value=pin;$('new-pin').value='';}
      else if(name==='save-wifi'){const ssid=$('wifi-ssid').value.trim();if(!ssid)throw new Error('Nhập tên mạng Wi-Fi.');await sendCommand(8,utf8(`${ssid}\n${$('wifi-pass').value}`));$('wifi-pass').value='';}
      else if(name==='save-mqtt'){const host=$('mqtt-host').value.trim(),port=Number($('mqtt-port').value)||1883,prefix=$('mqtt-prefix').value.trim()||'motogate/esp32-gate';await sendCommand(9,utf8(`${host}\n${port}\n${$('mqtt-user').value.trim()}\n${$('mqtt-pass').value}\n${prefix}`));$('mqtt-pass').value='';}
      notice('ESP32 đã nhận lệnh.');
    } catch(e) { notice(`Không thực hiện được: ${e.message}`); }
  }
  if (LOCAL_AUTH_BYPASS) {
    $('local-auth-warning').hidden = false;
    $('auth-description').textContent = 'WebAuthn được bỏ qua theo cờ kiểm thử local; PIN/HMAC ESP32 vẫn được giữ nguyên.';
    $('auth-status').textContent = 'Đã bỏ qua WebAuthn (local)';
    $('enroll-auth').disabled = true;
    $('auth-footer').textContent = 'Chế độ kiểm thử local đang bật. Gỡ ?devAuthBypass=1 khỏi URL để khôi phục WebAuthn.';
  } else if(localStorage.getItem(CREDENTIAL_KEY))$('auth-status').textContent='Đã đăng ký trên thiết bị này';
  $('transport').addEventListener('change',()=>{const mode=$('transport').value;$('lan-host').hidden=mode!=='lan';$('transport-hint').textContent=mode==='ble'?'BLE cần Chrome hoặc Edge và quyền Bluetooth.':mode==='lan'?'Wi-Fi LAN cần cùng mạng. Nếu lỗi, kiểm tra quyền mạng nội bộ và CORS của trình duyệt.':'MQTT web cần Broker bật WebSocket (ưu tiên WSS). ESP32 vẫn kết nối broker qua TCP đã cấu hình.';});
  $('transport').dispatchEvent(new Event('change'));
  $('connect-gate').addEventListener('click',async()=>{try{const mode=$('transport').value;if(mode==='ble')await connectBle();else if(mode==='lan')await connectLan();else await connectMqtt();}catch(e){await disconnectGate();notice(`Không kết nối được: ${e.message}`);}});
  $('disconnect-gate').addEventListener('click',disconnectGate);
  $('enroll-auth').addEventListener('click',async()=>{try{await requirePlatformAuth();$('auth-status').textContent='Đã xác thực trên thiết bị này';notice('Đăng ký xác thực thành công.');}catch(e){notice(`Xác thực chưa sẵn sàng: ${e.message}`);}});
  $('device-pin').addEventListener('input',()=>{const pinLength=$('device-pin').value.length;document.querySelectorAll('[data-command]').forEach(button=>button.disabled=!gateConnected||pinLength<4||pinLength>16);});
  document.querySelectorAll('[data-command]').forEach(button=>button.addEventListener('click',()=>action(button.dataset.command)));
  document.querySelectorAll('.nav-btn').forEach(button=>button.addEventListener('click',()=>{document.querySelectorAll('.nav-btn').forEach(b=>b.classList.toggle('active',b===button));const control=button.dataset.page==='control';$('monitor-page').hidden=control;$('control-page').hidden=!control;}));
  setConnected(false);renderStatus(latestStatus);
})();

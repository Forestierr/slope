/* ============================================================================
   SLOPE PWA — Web Bluetooth (1-2 capteurs), FlashDump 134o & Graphes COROS
   ============================================================================ */
(() => {
"use strict";

window.addEventListener("error", (ev) => {
  const box = document.getElementById("bleLog");
  if (box) box.textContent = `[JS ERR] ${ev.message}\n` + box.textContent;
});

const UUID = {
  SERVICE:    "534c0001-4500-4000-8000-00805f9b34fb",
  CONFIG:     "534c0002-4500-4000-8000-00805f9b34fb",
  LIVE_DATA:  "534c0003-4500-4000-8000-00805f9b34fb",
  SYNC:       "534c0004-4500-4000-8000-00805f9b34fb",
  FLASH_DUMP: "534c0005-4500-4000-8000-00805f9b34fb",
  STATUS:     "534c0006-4500-4000-8000-00805f9b34fb",
};

const state = {
  sensors: { R: null, L: null },
  vibHistory: [],
  loadHistory: [],
  dumpChunks: new Map(),
  dumpResolve: null,
  dumpActiveSide: null,
  syncTimer: null,
  syncT0Ms: performance.now(),
};

const $ = (id) => document.getElementById(id);

function logBle(msg) {
  const box = $("bleLog");
  const now = new Date().toLocaleTimeString("fr-FR", { hour12: false });
  box.textContent = `[${now}] ${msg}\n` + box.textContent;
}

function fmtDuration(sec) {
  const s = Math.max(0, Math.round(sec));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const r = s % 60;
  return h > 0
    ? `${h}:${String(m).padStart(2, "0")}:${String(r).padStart(2, "0")}`
    : `${m}:${String(r).padStart(2, "0")}`;
}

/* ============================================================================
   Navigation onglets
   ============================================================================ */
function switchTab(name) {
  document.querySelectorAll(".tab-panel").forEach((el) => el.classList.remove("active"));
  document.querySelectorAll(".tab-btn").forEach((el) => el.classList.remove("active"));
  $(`tab-${name}`).classList.add("active");
  document.querySelector(`.tab-btn[data-tab="${name}"]`).classList.add("active");
}

document.querySelectorAll(".tab-btn").forEach((btn) => {
  btn.addEventListener("click", () => switchTab(btn.dataset.tab));
});

/* ============================================================================
   Web Bluetooth : Connexion 1 ou 2 capteurs (SLOPE-R / SLOPE-L)
   ============================================================================ */
function formatSessionStamp() {
  const d = new Date();
  const pad = (n) => String(n).padStart(2, "0");
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}_${pad(d.getHours())}h${pad(d.getMinutes())}m${pad(d.getSeconds())}`;
}

function formatSlpFilename(side, stamp = formatSessionStamp()) {
  return `slope_${side}_${stamp}.slp`;
}

function updateBleButtons() {
  const active = [state.sensors.R, state.sensors.L].filter(Boolean);
  const anyConnected = active.length > 0;
  const anyRec = active.some((s) => s.isRecording);
  const allAutoPaused = anyRec && active.filter((s) => s.isRecording).every((s) => s.isAutoPaused);
  const totalBlocks = active.reduce((acc, s) => acc + (s.blocks || 0), 0);
  const isDumping = Boolean(state.dumpResolve);

  // Boutons connexion R / L (bascule Connecter / Déconnecter)
  ["R", "L"].forEach((side) => {
    const btn = $(`btnConnect${side}`);
    if (state.sensors[side]) {
      btn.textContent = `✕ Déconnecter SLOPE-${side}`;
    } else {
      btn.textContent = `+ Connecter SLOPE-${side}`;
    }
  });

  // États explicites des boutons Start / Stop / Effacer / Dump
  const btnStart = $("btnStartRec");
  const btnStop = $("btnStopRec");
  const btnErase = $("btnEraseFlash");
  const btnDump = $("btnDumpFlash");
  const recPill = $("recStatePill");

  btnStart.disabled = !anyConnected || anyRec || isDumping;
  btnStop.disabled = !anyConnected || !anyRec || isDumping;
  btnErase.disabled = !anyConnected || anyRec || isDumping;
  btnDump.disabled = !anyConnected || isDumping;

  btnStart.classList.toggle("btn-rec-active", anyRec && !allAutoPaused);
  btnStart.textContent = anyRec ? (allAutoPaused ? "⏸ Auto-pause" : "● En cours...") : "● Start Rec";
  btnStop.classList.toggle("btn-primary", anyRec);
  if (!isDumping) {
    btnDump.textContent = totalBlocks > 0
      ? `↓ Télécharger & Analyser Flash (${totalBlocks} blocs)`
      : "↓ Télécharger & Analyser Flash (.slp)";
  }

  if (!anyConnected) {
    recPill.className = "pill pill-muted";
    recPill.textContent = "Hors ligne";
  } else if (isDumping) {
    recPill.className = "pill pill-amber";
    recPill.textContent = "↓ Transfert...";
  } else if (anyRec && allAutoPaused) {
    recPill.className = "pill pill-amber";
    recPill.textContent = "⏸ Auto-pause";
  } else if (anyRec) {
    recPill.className = "pill pill-red pill-rec-live";
    recPill.textContent = "● REC actif";
  } else {
    recPill.className = "pill pill-green";
    recPill.textContent = "À l'arrêt";
  }

  $("topbarStatus").textContent = anyConnected
    ? `${active.length} capteur(s) BLE${anyRec ? (allAutoPaused ? " · Auto-pause" : " · ● REC") : " · Connecté"}`
    : "Prêt · BLE / Analyse";
}

async function connectSensor(side) {
  // Si déjà connecté sur ce côté -> déconnexion propre
  if (state.sensors[side]) {
    try {
      state.sensors[side].device.gatt.disconnect();
    } catch (_) {}
    return;
  }

  if (!navigator.bluetooth) {
    logBle("Web Bluetooth indisponible ici. Utilise Chrome/Edge sur PC ou Bluefy sur iPhone.");
    return;
  }
  const targetName = side === "L" ? "SLOPE-L" : "SLOPE-R";
  const otherSide = side === "L" ? "R" : "L";
  try {
    logBle(`Recherche de ${targetName}...`);
    const isIosOrBluefy = /iPad|iPhone|iPod|Bluefy/i.test(navigator.userAgent);
    const requestOptions = isIosOrBluefy
      ? {
          acceptAllDevices: true,
          optionalServices: [UUID.SERVICE],
        }
      : {
          filters: [
            { services: [UUID.SERVICE] },
            { name: targetName },
            { name: "SLOPE-U" },
          ],
          optionalServices: [UUID.SERVICE],
        };
    const device = await navigator.bluetooth.requestDevice(requestOptions);

    // Empêcher de connecter deux fois le même capteur physique sur R et L
    if (state.sensors[otherSide] && state.sensors[otherSide].device.id === device.id) {
      logBle(`Refusé : ${device.name || targetName} est déjà connecté sur SLOPE-${otherSide}.`);
      return;
    }

    const server = await device.gatt.connect();
    const service = await server.getPrimaryService(UUID.SERVICE);

    const chrConfig = await service.getCharacteristic(UUID.CONFIG);
    const chrLive   = await service.getCharacteristic(UUID.LIVE_DATA);
    const chrSync   = await service.getCharacteristic(UUID.SYNC);
    const chrDump   = await service.getCharacteristic(UUID.FLASH_DUMP);
    const chrStatus = await service.getCharacteristic(UUID.STATUS);

    const conn = {
      side,
      device,
      server,
      chrConfig,
      chrLive,
      chrSync,
      chrDump,
      chrStatus,
      isRecording: false,
      isAutoPaused: false,
      blocks: 0,
    };
    state.sensors[side] = conn;

    device.addEventListener("gattserverdisconnected", () => {
      state.sensors[side] = null;
      $(`pill${side}`).className = "pill pill-muted";
      $(`pill${side}`).textContent = "Déconnecté";
      $(`meta${side}`).textContent = side === "L" ? "Optionnel (mode bi-capteur)" : "En attente de connexion BLE...";
      $(`batt${side}`).textContent = "-- V";
      logBle(`${device.name || targetName} déconnecté.`);
      updateBleButtons();
    });

    // Status initial + notifications
    const handleStatus = (dv) => {
      if (dv.byteLength < 16) return;
      const fwMaj = dv.getUint8(0);
      const fwMin = dv.getUint8(1);
      const flags = dv.getUint8(3);
      const battMv = dv.getUint16(4, true);
      const tempC = dv.getInt16(6, true) / 100.0;
      const blocks = dv.getUint32(8, true);
      const isRec = Boolean(flags & 2);
      const isSim = Boolean(flags & 8);
      const isAutoPaused = Boolean(flags & 16);

      conn.isRecording = isRec;
      conn.isAutoPaused = isAutoPaused;
      conn.blocks = blocks;

      if (isRec && isAutoPaused) {
        $(`pill${side}`).className = "pill pill-amber";
        $(`pill${side}`).textContent = "⏸ Pause auto";
      } else if (isRec) {
        $(`pill${side}`).className = "pill pill-red pill-rec-live";
        $(`pill${side}`).textContent = "● REC";
      } else {
        $(`pill${side}`).className = "pill pill-green";
        $(`pill${side}`).textContent = "Connecté";
      }
      $(`meta${side}`).textContent = `FW v${fwMaj}.${fwMin} · ${isSim ? "SIM" : "LSM6DS3"} · ${tempC.toFixed(1)}°C · Flash: ${blocks} blocs`;
      $(`batt${side}`).textContent = battMv > 0 ? `${(battMv / 1000).toFixed(2)} V` : "USB";
      updateBleButtons();
    };

    const stVal = await chrStatus.readValue();
    handleStatus(stVal);
    await chrStatus.startNotifications();
    chrStatus.addEventListener("characteristicvaluechanged", (e) => handleStatus(e.target.value));

    // LiveData (150 octets = 10 échantillons à 104 Hz)
    await chrLive.startNotifications();
    chrLive.addEventListener("characteristicvaluechanged", (e) => {
      const dv = e.target.value;
      if (dv.byteLength < 24) return;
      const count = dv.getUint8(8);
      const lastOff = 10 + (count - 1) * 14;
      if (lastOff + 14 > dv.byteLength) return;

      const ax = (dv.getInt16(lastOff + 0, true) * 16.0) / 32767.0;
      const ay = (dv.getInt16(lastOff + 2, true) * 16.0) / 32767.0;
      const az = (dv.getInt16(lastOff + 4, true) * 16.0) / 32767.0;
      const gx = (dv.getInt16(lastOff + 6, true) * 2000.0) / 32767.0;
      const vibMg = dv.getUint16(lastOff + 12, true);
      const loadG = Math.hypot(ax, ay, az);

      $("liveVibVal").textContent = String(vibMg);
      $("liveLoadVal").textContent = loadG.toFixed(2);
      $("liveRollVal").textContent = gx.toFixed(0);

      const pill = $("liveStylePill");
      if (vibMg < 100) {
        pill.className = "pill pill-green";
        pill.textContent = "Carving propre";
      } else if (vibMg > 250) {
        pill.className = "pill pill-red";
        pill.textContent = "Dérapage";
      } else {
        pill.className = "pill pill-amber";
        pill.textContent = "Mixte";
      }

      const pct = Math.min(98, Math.max(2, (vibMg / 500.0) * 100.0));
      $("vibGaugeMarker").style.left = `${pct}%`;

      state.vibHistory.push(vibMg);
      if (state.vibHistory.length > 75) state.vibHistory.shift();
      state.loadHistory.push(loadG);
      if (state.loadHistory.length > 75) state.loadHistory.shift();

      drawSpectrumBars($("sparkVib"), state.vibHistory, 500);
      drawSparkLine($("sparkLoad"), state.loadHistory, "#E93B77", 0.5, 2.5);
    });

    // Sync NTP ping-pong
    await chrSync.startNotifications();
    chrSync.addEventListener("characteristicvaluechanged", (e) => {
      const dv = e.target.value;
      if (dv.byteLength < 16) return;
      const t1Us = Number(dv.getBigUint64(0, true));
      const nowUs = Math.round((performance.now() - state.syncT0Ms) * 1000);
      const rttMs = (nowUs - t1Us) / 1000.0;
      $("syncRttLabel").textContent = `RTT: ${rttMs.toFixed(1)} ms`;
    });

    // FlashDump notifications (134 octets)
    await chrDump.startNotifications();
    chrDump.addEventListener("characteristicvaluechanged", (e) => {
      if (state.dumpActiveSide && state.dumpActiveSide !== side) return;
      const dv = e.target.value;
      if (dv.byteLength < 6) return;
      const blkIdx = dv.getUint32(0, true);
      const chunkId = dv.getUint8(4);
      if (blkIdx === 0xffffffff) {
        if (state.dumpResolve) state.dumpResolve();
        return;
      }
      if (dv.byteLength >= 134) {
        const chunkBytes = new Uint8Array(dv.buffer, dv.byteOffset + 6, 128).slice();
        if (!state.dumpChunks.has(blkIdx)) state.dumpChunks.set(blkIdx, {});
        state.dumpChunks.get(blkIdx)[chunkId] = chunkBytes;
        if (state.dumpResolve) {
          $("btnDumpFlash").textContent = `↓ Transfert SLOPE-${side} (${state.dumpChunks.size} blocs)...`;
        }
      }
    });

    // Lancer le ping Sync toutes les 10 s sur tous les capteurs connectés
    if (!state.syncTimer) {
      state.syncTimer = setInterval(async () => {
        const connected = [state.sensors.R, state.sensors.L].filter(Boolean);
        for (const sensor of connected) {
          const buf = new ArrayBuffer(8);
          new DataView(buf).setBigUint64(0, BigInt(Math.round((performance.now() - state.syncT0Ms) * 1000)), true);
          try {
            await sensor.chrSync.writeValueWithoutResponse(buf);
          } catch (_) {}
        }
      }, 10000);
    }

    logBle(`Connecté à ${device.name || targetName} (${side}). Flux 104 Hz actif.`);
    updateBleButtons();
  } catch (err) {
    logBle(`Erreur BLE : ${err.message}`);
  }
}

async function sendConfigOpcode(opcode, label) {
  const active = [state.sensors.R, state.sensors.L].filter(Boolean);
  if (!active.length) return;
  if (opcode === 0x02 && !confirm("Effacer toute la mémoire Flash du capteur ?")) {
    return;
  }
  for (const s of active) {
    await s.chrConfig.writeValue(new Uint8Array([opcode]));
    if (opcode === 0x01) {
      s.isRecording = true;
      s.isAutoPaused = false;
    } else if (opcode === 0x00) {
      s.isRecording = false;
      s.isAutoPaused = false;
    } else if (opcode === 0x02) {
      s.isRecording = false;
      s.isAutoPaused = false;
      s.blocks = 0;
    }
  }
  logBle(`Commande envoyée (${active.length} capteur) : ${label}`);
  updateBleButtons();
}

async function dumpSingleSensor(s, stamp, idxLabel) {
  state.dumpChunks.clear();
  state.dumpActiveSide = s.side;
  logBle(`Téléchargement FlashDump BLE SLOPE-${s.side} ${idxLabel}...`);

  const done = new Promise((resolve) => {
    state.dumpResolve = resolve;
    setTimeout(resolve, 60000);
  });
  updateBleButtons();
  $("btnDumpFlash").textContent = `↓ Transfert SLOPE-${s.side} ${idxLabel}...`;

  const req = new ArrayBuffer(8);
  const dv = new DataView(req);
  dv.setUint32(0, 0, true);
  dv.setUint32(4, 0, true);
  await s.chrDump.writeValue(req);
  await done;
  state.dumpResolve = null;
  state.dumpActiveSide = null;

  const sorted = [...state.dumpChunks.keys()].sort((a, b) => a - b);
  const complete = sorted.filter((k) => state.dumpChunks.get(k)[0] && state.dumpChunks.get(k)[1]);
  if (complete.length === 0) {
    logBle(`SLOPE-${s.side} : aucun bloc reçu (Flash vide ?).`);
    return null;
  }

  const out = new Uint8Array(complete.length * 256);
  complete.forEach((blkIdx, i) => {
    out.set(state.dumpChunks.get(blkIdx)[0], i * 256);
    out.set(state.dumpChunks.get(blkIdx)[1], i * 256 + 128);
  });

  const fname = formatSlpFilename(s.side, stamp);
  logBle(`FlashDump SLOPE-${s.side} OK : ${complete.length} blocs (${out.byteLength} o) → ${fname}`);
  const resp = await fetch(`/api/analyze/upload?name=${encodeURIComponent(fname)}&save=1`, {
    method: "POST",
    body: out,
  });
  const payload = await resp.json();
  if (payload.error) {
    logBle(`Erreur décodage SLOPE-${s.side} : ${payload.error}`);
    return null;
  }
  return { side: s.side, fname, payload };
}

async function runFlashDumpBle() {
  const targets = [state.sensors.R, state.sensors.L].filter(Boolean);
  if (!targets.length) return;

  const stamp = formatSessionStamp();
  const dumped = {};
  for (let i = 0; i < targets.length; i++) {
    const label = targets.length > 1 ? `(${i + 1}/${targets.length})` : "";
    const res = await dumpSingleSensor(targets[i], stamp, label);
    if (res) dumped[res.side] = res;
  }
  updateBleButtons();
  refreshLocalFiles();

  if (dumped.R && dumped.L) {
    logBle("Analyse bi-capteur SLOPE-R + SLOPE-L...");
    const resp = await fetch(
      `/api/analyze/dual?r=${encodeURIComponent(dumped.R.fname)}&l=${encodeURIComponent(dumped.L.fname)}`
    );
    const dualPayload = await resp.json();
    if (!dualPayload.error) {
      renderAnalysis(dualPayload);
      switchTab("analysis");
      return;
    }
    logBle(`Repli mono-capteur : ${dualPayload.error}`);
  }

  const single = dumped.R || dumped.L;
  if (single) {
    renderAnalysis(single.payload);
    switchTab("analysis");
  }
}

/* ============================================================================
   Rendu des graphiques Canvas (Style COROS : lignes nettes, moyenne rouge,
   histogramme haute densité & carte topographique fluo #D4FF00)
   ============================================================================ */
function prepCanvas(canvas) {
  const dpr = window.devicePixelRatio || 1;
  const rect = canvas.getBoundingClientRect();
  const w = Math.max(100, rect.width);
  const h = Math.max(50, rect.height);
  canvas.width = Math.round(w * dpr);
  canvas.height = Math.round(h * dpr);
  const ctx = canvas.getContext("2d");
  ctx.scale(dpr, dpr);
  return { ctx, w, h };
}

function drawSpectrumBars(canvas, values, maxVal) {
  const { ctx, w, h } = prepCanvas(canvas);
  ctx.clearRect(0, 0, w, h);
  if (!values.length) return;
  const barW = Math.max(2, w / 75 - 1);
  values.forEach((v, idx) => {
    const frac = Math.min(1, v / maxVal);
    const bh = Math.max(3, frac * (h - 6));
    ctx.fillStyle = v < 90 ? "#38BDF8" : v < 180 ? "#84CC16" : v < 300 ? "#FF9500" : "#EF4444";
    ctx.fillRect(idx * (barW + 1), h - bh, barW, bh);
  });
}

function drawSparkLine(canvas, values, color, minV, maxV) {
  const { ctx, w, h } = prepCanvas(canvas);
  ctx.clearRect(0, 0, w, h);
  if (values.length < 2) return;
  ctx.strokeStyle = color;
  ctx.lineWidth = 1.8;
  ctx.beginPath();
  values.forEach((v, i) => {
    const x = (i / (values.length - 1)) * w;
    const y = h - 4 - ((Math.min(maxV, Math.max(minV, v)) - minV) / (maxV - minV)) * (h - 8);
    if (i === 0) ctx.moveTo(x, y);
    else ctx.lineTo(x, y);
  });
  ctx.stroke();
}

function drawCorosLineChart(canvas, xs, ys, color, opts = {}) {
  const { ctx, w, h } = prepCanvas(canvas);
  ctx.clearRect(0, 0, w, h);
  if (!xs || xs.length < 2) return;

  const padL = 36, padR = 10, padT = 10, padB = 22;
  const pw = w - padL - padR;
  const ph = h - padT - padB;

  const xMin = xs[0], xMax = xs[xs.length - 1];
  const yMin = opts.yMin !== undefined ? opts.yMin : Math.min(...ys);
  const yMax = opts.yMax !== undefined ? opts.yMax : Math.max(...ys, yMin + 1);
  const dx = Math.max(xMax - xMin, 1e-6);
  const dy = Math.max(yMax - yMin, 1e-6);

  // Repères Y discrets (gauche uniquement, style COROS)
  ctx.fillStyle = "#8A93A2";
  ctx.font = "11px -apple-system, sans-serif";
  ctx.textAlign = "right";
  const ticks = 3;
  for (let i = 0; i <= ticks; i++) {
    const f = i / ticks;
    const y = padT + f * ph;
    const val = yMax - f * (yMax - yMin);
    ctx.strokeStyle = "rgba(42, 49, 64, 0.45)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(padL, y);
    ctx.lineTo(w - padR, y);
    ctx.stroke();
    ctx.fillText(val.toFixed(0), padL - 6, y + 3);
  }

  // Ligne de base X + 3 repères
  ctx.textAlign = "center";
  [0, 0.5, 1].forEach((f) => {
    const x = padL + f * pw;
    const val = xMin + f * dx;
    ctx.fillText(`${Math.round(val)}${opts.xUnit || ""}`, x, h - 5);
  });

  // Ligne moyenne horizontale pointillée rouge (signature COROS)
  const avg = ys.reduce((a, b) => a + b, 0) / ys.length;
  const yAvg = padT + (1 - (avg - yMin) / dy) * ph;
  ctx.save();
  ctx.strokeStyle = "rgba(230, 46, 45, 0.72)";
  ctx.setLineDash([3, 3]);
  ctx.lineWidth = 1.2;
  ctx.beginPath();
  ctx.moveTo(padL, yAvg);
  ctx.lineTo(w - padR, yAvg);
  ctx.stroke();
  ctx.restore();

  // Courbe principale nette (sans remplissage)
  ctx.strokeStyle = color;
  ctx.lineWidth = 1.8;
  ctx.lineJoin = "round";
  ctx.beginPath();
  for (let i = 0; i < xs.length; i++) {
    const x = padL + ((xs[i] - xMin) / dx) * pw;
    const y = padT + (1 - (ys[i] - yMin) / dy) * ph;
    if (i === 0) ctx.moveTo(x, y);
    else ctx.lineTo(x, y);
  }
  ctx.stroke();
}

function drawCorosMap(canvas, mapData) {
  const { ctx, w, h } = prepCanvas(canvas);
  ctx.clearRect(0, 0, w, h);
  const bg = mapData.bg || [];
  if (bg.length < 2) return;

  const es = bg.map((p) => p[0]);
  const ns = bg.map((p) => p[1]);
  const eMin = Math.min(...es), eMax = Math.max(...es);
  const nMin = Math.min(...ns), nMax = Math.max(...ns);
  const pad = 26;
  const scale = Math.min((w - 2 * pad) / Math.max(eMax - eMin, 10), (h - 2 * pad) / Math.max(nMax - nMin, 10));
  const offX = (w - (eMax - eMin) * scale) / 2;
  const offY = (h - (nMax - nMin) * scale) / 2;
  const toXY = (e, n) => [offX + (e - eMin) * scale, h - offY - (n - nMin) * scale];

  // Courbes de niveau / grille topo discrète
  ctx.strokeStyle = "rgba(42, 49, 64, 0.35)";
  ctx.lineWidth = 1;
  for (let gx = 40; gx < w; gx += 60) {
    ctx.beginPath(); ctx.moveTo(gx, 0); ctx.lineTo(gx, h); ctx.stroke();
  }
  for (let gy = 40; gy < h; gy += 60) {
    ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(w, gy); ctx.stroke();
  }

  // Remontées / liaisons en gris discret
  ctx.strokeStyle = "rgba(148, 163, 184, 0.38)";
  ctx.lineWidth = 1.6;
  ctx.beginPath();
  bg.forEach((p, i) => {
    const [x, y] = toXY(p[0], p[1]);
    if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
  });
  ctx.stroke();

  // Descentes en Jaune-Vert fluo COROS (#D4FF00)
  (mapData.runs || []).forEach((r) => {
    if (!r.pts || r.pts.length < 2) return;
    ctx.strokeStyle = "#D4FF00";
    ctx.lineWidth = 2.6;
    ctx.lineCap = "round";
    ctx.beginPath();
    r.pts.forEach((p, i) => {
      const [x, y] = toXY(p[0], p[1]);
      if (i === 0) ctx.moveTo(x, y); else ctx.lineTo(x, y);
    });
    ctx.stroke();
  });

  // Marqueurs pilules noirs bordés blanc (1, 2, 3...) sur un échantillon lisible
  const runs = mapData.runs || [];
  const stepLbl = Math.max(1, Math.ceil(runs.length / 8));
  runs.forEach((r, idx) => {
    if (idx % stepLbl !== 0 && idx !== runs.length - 1) return;
    const [x, y] = toXY(r.start[0], r.start[1]);
    ctx.fillStyle = "#0D111A";
    ctx.strokeStyle = "#FFFFFF";
    ctx.lineWidth = 1.2;
    ctx.beginPath();
    ctx.roundRect(x - 10, y - 8, 20, 16, 8);
    ctx.fill();
    ctx.stroke();
    ctx.fillStyle = "#FFFFFF";
    ctx.font = "bold 10px -apple-system, sans-serif";
    ctx.textAlign = "center";
    ctx.fillText(String(r.index), x, y + 3.5);
  });
}

/* ============================================================================
   Affichage de l'onglet Analyse (Montre .fit/.gpx, Simulation 3D ou .slp)
   ============================================================================ */
function makeGridCell(value, unit, label, pillHtml = "") {
  return `
    <div class="kpi-cell">
      <div class="val-row">
        <span class="kpi-sm num">${value}</span>
        ${unit ? `<span class="unit">${unit}</span>` : ""}
        ${pillHtml}
      </div>
      <div class="sub-label">${label}</div>
    </div>`;
}

function renderAnalysis(data) {
  $("anHeroVal").textContent = data.hero_value;
  $("anHeroUnit").textContent = data.hero_unit;
  $("anHeroLabel").textContent = data.hero_label;
  $("anTitle").textContent = data.title;
  $("anDate").textContent = data.date_utc;

  const grid = $("anGrid3");
  const mapCard = $("mapCard");
  const c1 = $("chartCard1"), c2 = $("chartCard2"), dl = $("detailListCard");
  const coachCard = $("coachCard"), eventsCard = $("eventsCard"), stravaRow = $("stravaActionRow");

  // Coach Slope & Strava (disponibles sur analyses IMU / Fusion)
  if (data.strava_summary) {
    stravaRow.style.display = "flex";
    $("btnCopyStrava").dataset.summary = data.strava_summary;
  } else {
    stravaRow.style.display = "none";
  }

  if (data.coach_tips && data.coach_tips.length) {
    coachCard.style.display = "block";
    $("coachList").innerHTML = data.coach_tips
      .map((tip) => {
        const cls = tip.severity === "high" ? "pill-red" : tip.severity === "positive" ? "pill-green" : "pill-amber";
        return `
        <div class="list-item" style="cursor:default;align-items:flex-start;gap:10px;">
          <div>
            <div class="list-title">${tip.title} <span class="pill ${cls}">${tip.badge}</span></div>
            <div class="list-sub" style="line-height:1.45;margin-top:4px;">${tip.detail}</div>
          </div>
        </div>`;
      })
      .join("");
  } else {
    coachCard.style.display = "none";
  }

  const jumps = data.jumps || [];
  const falls = data.falls || [];
  if (jumps.length || falls.length) {
    eventsCard.style.display = "block";
    const jHtml = jumps
      .map(
        (j) => `
      <div class="list-item" style="cursor:default;">
        <div>
          <div class="list-title">Saut #${j.index} · ${j.trick} <span class="pill pill-green">${j.airtime_s}s</span></div>
          <div class="list-sub">t=${j.t_s}s · Hauteur ~${j.height_m} m · Longueur ~${j.length_m} m · Réception ${j.impact_g} g</div>
        </div>
      </div>`
      )
      .join("");
    const fHtml = falls
      .map(
        (f) => `
      <div class="list-item" style="cursor:default;">
        <div>
          <div class="list-title">Chute #${f.index} <span class="pill pill-red">${f.impact_g} g</span></div>
          <div class="list-sub">t=${f.t_s}s · Arrêt ${f.still_s}s · ${f.cause}</div>
        </div>
      </div>`
      )
      .join("");
    $("eventsList").innerHTML = jHtml + fHtml;
  } else {
    eventsCard.style.display = "none";
  }

  if (data.kind === "watch") {
    const m = data.metrics;
    mapCard.style.display = "block";
    $("mapTitlePill").textContent = `${m.runs} descentes détectées`;
    $("mapAltPill").textContent = `${m.alt_min} m → ${m.alt_max} m`;
    requestAnimationFrame(() => drawCorosMap($("mapCanvas"), data.map));

    grid.innerHTML = [
      makeGridCell(m.runs, "", "Descentes"),
      makeGridCell(fmtDuration(m.ski_time_s), "", "Temps descente"),
      makeGridCell(m.avg_speed_kmh, "km/h", "Vitesse moy"),
      makeGridCell(m.max_speed_kmh, "km/h", "Vitesse Max"),
      makeGridCell(m.mean_slope_deg, "°", "Pente moy"),
      makeGridCell(m.drop_m, "m", "D-"),
      makeGridCell(m.avg_hr, "bpm", "FC moy"),
      makeGridCell(m.max_hr, "bpm", "FC Max"),
      makeGridCell(fmtDuration(m.lift_time_s), "", "Remontées"),
    ].join("");

    c1.style.display = "block";
    $("chartTitle1").textContent = "Vitesse (km/h)";
    $("chartStats1").innerHTML = `Max <strong class="num">${m.max_speed_kmh}</strong> Moy <strong class="num">${m.avg_speed_kmh}</strong>`;
    requestAnimationFrame(() =>
      drawCorosLineChart($("chart1"), data.series.t_min, data.series.speed_kmh, "#4CE14C", {
        yMin: 0, xUnit: "m",
      })
    );

    c2.style.display = "block";
    $("chartTitle2").textContent = "Fréquence cardiaque (bpm)";
    $("chartStats2").innerHTML = `Max <strong class="num">${m.max_hr}</strong> Moy <strong class="num">${m.avg_hr}</strong>`;
    requestAnimationFrame(() =>
      drawCorosLineChart($("chart2"), data.series.t_min, data.series.hr_bpm, "#38BDF8", {
        yMin: 60, yMax: Math.max(185, m.max_hr + 10), xUnit: "m",
      })
    );

    dl.style.display = "block";
    $("detailListTitle").textContent = `Détail des ${data.runs.length} descentes`;
    $("detailList").innerHTML = data.runs
      .map(
        (r) => `
      <div class="list-item" style="cursor:default;">
        <div>
          <div class="list-title">Run #${r.index} · ${r.start_utc} <span class="pill pill-green">${r.slope_deg}°</span></div>
          <div class="list-sub">${r.dist_km} km · D- ${r.drop_m} m · ${r.duration_s} s · FC ${r.hr_avg} bpm</div>
        </div>
        <div style="text-align:right;">
          <div class="num" style="font-size:20px;color:#4CE14C;">${r.max_kmh} <span class="unit">km/h</span></div>
          <div class="list-sub">moy ${r.avg_kmh}</div>
        </div>
      </div>`
      )
      .join("");
  } else if (data.kind === "imu") {
    const m = data.metrics;
    mapCard.style.display = "none";
    const carveBadge =
      m.carving_pct >= 65
        ? `<span class="pill pill-green">Pur</span>`
        : m.carving_pct < 40
        ? `<span class="pill pill-red">Dérapé</span>`
        : `<span class="pill pill-amber">Mixte</span>`;

    grid.innerHTML = [
      makeGridCell(m.turns, "", "Virages"),
      makeGridCell(m.mean_edge_deg, "°", "Carre Max moy"),
      makeGridCell(m.carving_pct, "%", "Carving", carveBadge),
      makeGridCell(m.symmetry_pct, "%", "Symétrie G/D"),
      makeGridCell(m.jumps ?? 0, "", "Sauts"),
      makeGridCell(m.falls ?? 0, "", "Chutes"),
    ].join("");

    c1.style.display = "block";
    $("chartTitle1").textContent = "Angle de Carre 3D (°)";
    $("chartStats1").innerHTML = `Moy max <strong class="num">${m.mean_edge_deg}°</strong>`;
    requestAnimationFrame(() =>
      drawCorosLineChart($("chart1"), data.series.t_s, data.series.edge_deg, "#38BDF8", {
        yMin: -80, yMax: 80, xUnit: "s",
      })
    );

    c2.style.display = "block";
    $("chartTitle2").textContent = "Vibration Neige 50–190 Hz (mg)";
    $("chartStats2").innerHTML = `Carving <strong class="num">${m.carving_pct}%</strong>`;
    requestAnimationFrame(() =>
      drawCorosLineChart($("chart2"), data.series.t_s, data.series.vib_mg, "#FF9500", {
        yMin: 0, xUnit: "s",
      })
    );

    dl.style.display = "block";
    $("detailListTitle").textContent = `Détail des ${data.turns.length} virages`;
    $("detailList").innerHTML = data.turns
      .map((t) => {
        const cls = t.carving_pct >= 65 ? "pill-green" : t.carving_pct < 40 ? "pill-red" : "pill-amber";
        return `
        <div class="list-item" style="cursor:default;">
          <div>
            <div class="list-title">#${t.index} ${t.side} <span class="pill ${cls}">${t.carving_pct}%</span></div>
            <div class="list-sub">${t.t_start}s · durée ${t.duration_s}s · ${t.load_g}g · vib ${t.vib_mg} mg</div>
          </div>
          <div class="num" style="font-size:22px;color:#38BDF8;">${t.max_edge_deg}<span class="unit">°</span></div>
        </div>`;
      })
      .join("");
  } else if (data.kind === "slp") {
    const m = data.metrics;
    mapCard.style.display = "none";
    const cells = [
      makeGridCell(m.blocks, "", "Blocs Flash"),
      makeGridCell(m.samples, "", "Échantillons"),
      makeGridCell(m.carving_pct, "%", "Zone Carving"),
      makeGridCell(m.vib_min_mg, "mg", "Vib min"),
      makeGridCell(m.vib_max_mg, "mg", "Vib max"),
      makeGridCell(m.max_load_g, "g", "Charge max"),
    ];
    if (data.dual_metrics) {
      const dm = data.dual_metrics;
      cells.push(
        makeGridCell(dm.edge_similarity_pct, "%", "Similarité carres"),
        makeGridCell(dm.parallel_score_pct, "%", "Parallélisme"),
        makeGridCell(dm.outside_balance_pct, "%", "Appui ski ext.")
      );
    }
    grid.innerHTML = cells.join("");

    c1.style.display = "block";
    $("chartTitle1").textContent = "Vibration Neige 50–190 Hz (mg)";
    $("chartStats1").innerHTML = `Min <strong class="num">${m.vib_min_mg}</strong> Max <strong class="num">${m.vib_max_mg}</strong>`;
    requestAnimationFrame(() =>
      drawCorosLineChart($("chart1"), data.series.t_s, data.series.vib_mg, "#FF9500", {
        yMin: 0, xUnit: "s",
      })
    );

    c2.style.display = "block";
    $("chartTitle2").textContent = "Vitesse de roulis Gyro X (°/s)";
    $("chartStats2").innerHTML = `Charge <strong class="num">${m.max_load_g}g</strong>`;
    requestAnimationFrame(() =>
      drawCorosLineChart($("chart2"), data.series.t_s, data.series.gyro_roll_dps, "#38BDF8", {
        xUnit: "s",
      })
    );
    dl.style.display = "none";
  }
}

/* ============================================================================
   Chargement fichiers locaux, fusion .slp + .fit, upload iPhone/PC et démo 3D
   ============================================================================ */
async function refreshLocalFiles() {
  try {
    const res = await fetch("/api/files");
    const data = await res.json();
    const list = $("localFilesList");
    const selSlp = $("selectSlp");
    const selWatch = $("selectWatch");

    const slpFiles = data.files.filter((f) => f.ext === ".slp");
    const watchFiles = data.files.filter((f) => f.ext === ".fit" || f.ext === ".gpx");
    selSlp.innerHTML =
      `<option value="">-- Choisir un fichier .slp --</option>` +
      slpFiles.map((f) => `<option value="${f.name}">${f.name} (${f.size_kb} Ko)</option>`).join("");
    selWatch.innerHTML =
      `<option value="">-- Choisir une trace montre .fit / .gpx --</option>` +
      watchFiles.map((f) => `<option value="${f.name}">${f.name} (${f.size_kb} Ko)</option>`).join("");
    if (slpFiles.length) selSlp.value = slpFiles[0].name;
    if (watchFiles.length) selWatch.value = watchFiles[0].name;

    if (!data.files.length) {
      list.innerHTML = `<div class="sub-label">Aucun fichier .fit / .gpx / .slp dans data/raw/.</div>`;
      return;
    }
    list.innerHTML = data.files
      .map(
        (f) => `
      <div class="list-item" data-file="${f.name}">
        <div>
          <div class="list-title">${f.name}</div>
          <div class="list-sub">${f.size_kb} Ko · ${f.ext.toUpperCase()}</div>
        </div>
        <div class="list-actions">
          <span class="pill pill-green">Ouvrir →</span>
          <button class="btn-icon-del" data-del="${f.name}" title="Supprimer ${f.name}" aria-label="Supprimer ${f.name}">✕</button>
        </div>
      </div>`
      )
      .join("");
    list.querySelectorAll(".list-item").forEach((el) => {
      el.addEventListener("click", async () => {
        const resp = await fetch(`/api/analyze/local?file=${encodeURIComponent(el.dataset.file)}`);
        const payload = await resp.json();
        if (!payload.error) {
          renderAnalysis(payload);
          switchTab("analysis");
        }
      });
    });
    list.querySelectorAll(".btn-icon-del").forEach((btn) => {
      btn.addEventListener("click", async (e) => {
        e.stopPropagation();
        const fname = btn.dataset.del;
        if (!confirm(`Supprimer définitivement "${fname}" ?`)) return;
        const resp = await fetch(`/api/files?file=${encodeURIComponent(fname)}`, { method: "DELETE" });
        const payload = await resp.json();
        if (payload.error) {
          alert(payload.error);
          return;
        }
        refreshLocalFiles();
      });
    });
  } catch (_) {}
}

$("btnFuseLocal").addEventListener("click", async () => {
  const slp = $("selectSlp").value;
  const watch = $("selectWatch").value;
  if (!slp || !watch) {
    alert("Sélectionne un fichier .slp ET une trace montre (.fit ou .gpx).");
    return;
  }
  const resp = await fetch(`/api/analyze/fuse?slp=${encodeURIComponent(slp)}&watch=${encodeURIComponent(watch)}`);
  const payload = await resp.json();
  if (!payload.error) {
    renderAnalysis(payload);
    switchTab("analysis");
  } else {
    alert(payload.error);
  }
});

$("btnCopyStrava").addEventListener("click", async () => {
  const txt = $("btnCopyStrava").dataset.summary || "";
  if (!txt) return;
  try {
    await navigator.clipboard.writeText(txt);
    $("btnCopyStrava").textContent = "✓ Résumé Strava copié !";
    setTimeout(() => ($("btnCopyStrava").textContent = "Copier résumé pour Strava"), 2000);
  } catch (_) {
    prompt("Copie ce résumé pour Strava :", txt);
  }
});

$("btnConnectR").addEventListener("click", () => connectSensor("R"));
$("btnConnectL").addEventListener("click", () => connectSensor("L"));
$("btnStartRec").addEventListener("click", () => sendConfigOpcode(0x01, "Start Recording"));
$("btnStopRec").addEventListener("click", () => sendConfigOpcode(0x00, "Stop Recording"));
$("btnEraseFlash").addEventListener("click", () => sendConfigOpcode(0x02, "Erase Flash"));
$("btnDumpFlash").addEventListener("click", () => runFlashDumpBle());
$("btnRefreshFiles").addEventListener("click", refreshLocalFiles);

$("btnPickFile").addEventListener("click", () => $("fileInput").click());
$("fileInput").addEventListener("change", async (e) => {
  const file = e.target.files[0];
  if (!file) return;
  const buf = await file.arrayBuffer();
  const resp = await fetch(`/api/analyze/upload?name=${encodeURIComponent(file.name)}`, {
    method: "POST",
    body: buf,
  });
  const payload = await resp.json();
  if (!payload.error) {
    renderAnalysis(payload);
    switchTab("analysis");
  } else {
    alert(payload.error);
  }
});

document.querySelectorAll("[data-sim]").forEach((btn) => {
  btn.addEventListener("click", async () => {
    const resp = await fetch(`/api/analyze/sim?mode=${btn.dataset.sim}`);
    const payload = await resp.json();
    renderAnalysis(payload);
    switchTab("analysis");
  });
});

// Initialisation
if (!navigator.bluetooth) {
  $("bleSupportBadge").textContent = "BLE: Bluefy / Chrome requis";
  $("bleSupportBadge").className = "pill pill-amber";
} else {
  $("bleSupportBadge").textContent = "Web BLE Actif";
  $("bleSupportBadge").className = "pill pill-green";
}

if ("serviceWorker" in navigator) {
  navigator.serviceWorker.register("/sw.js").catch(() => {});
}

refreshLocalFiles();
})();

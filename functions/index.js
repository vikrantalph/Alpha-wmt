const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getDatabaseWithUrl } = require('firebase-admin/database');
const { getMessaging } = require('firebase-admin/messaging');
const { onValueCreated } = require('firebase-functions/v2/database');
const { onDocumentCreated } = require('firebase-functions/v2/firestore');
const { onSchedule } = require('firebase-functions/v2/scheduler');
const { closeEmptyRooms } = require('./music_rooms');

initializeApp();

const chatDatabaseUrl =
  'https://thealphaagency-1e87c-default-rtdb.asia-southeast1.firebasedatabase.app';

function keyOf(id) {
  return String(id ?? '').trim().toUpperCase().replace(/[.$#[\]/]/g, '_');
}

async function activeDevices() {
  try {
    const snap = await getDatabaseWithUrl(chatDatabaseUrl)
      .ref('chat/active_devices')
      .get();
    return snap.val() || {};
  } catch (error) {
    console.error('Open devices were not read:', error);
    return {};
  }
}

function flagOn(value) {
  if (value == null) return true;
  if (typeof value === 'boolean') return value;
  return String(value).toLowerCase() !== 'false';
}

function roomOpen(sessions, roomId) {
  const room = String(roomId || '').trim();
  if (!room) return false;
  return sessions.some(
    (session) =>
      session.open === true &&
      String(session.open_room || '') === room,
  );
}

function chatTargets({ chat, notifyMessages, roomIsOpen, phoneOpen, softwareOpen }) {
  if (chat && roomIsOpen) return { phone: false, software: false };
  if (chat) {
    return { phone: notifyMessages, software: true };
  }
  const phone = !softwareOpen || phoneOpen;
  const software = !phoneOpen || softwareOpen;
  return { phone, software };
}

function freshSessions(activity, ids) {
  const now = Date.now();
  const sessions = [];
  for (const id of ids) {
    const entry = activity[id];
    if (!entry || typeof entry !== 'object') continue;
    for (const session of Object.values(entry)) {
      if (!session || typeof session !== 'object') continue;
      if (typeof session.at !== 'number' || now - session.at > 90 * 1000) continue;
      sessions.push(session);
    }
  }
  return sessions;
}

async function adminIdSet(db) {
  const config = await db.doc('appconst/config').get();
  const adminIds = config.get('admin_ids');
  if (!Array.isArray(adminIds)) return new Set();
  return new Set(adminIds.map(keyOf).filter(Boolean));
}

async function deviceTokensFor(db, ids) {
  const tokens = [];
  const seen = new Set();
  const wanted = ids == null ? null : new Set([...ids].map(keyOf).filter(Boolean));
  if (wanted && wanted.size === 0) return tokens;
  const users = await db.collection('user').get();
  for (const doc of users.docs) {
    const id = keyOf(doc.get('employee_id') || doc.id);
    const docId = keyOf(doc.id);
    if (wanted && !wanted.has(id) && !wanted.has(docId)) continue;
    for (const field of ['fcm_token', 'fcm_token_software']) {
      const token = doc.get(field);
      if (typeof token !== 'string' || !token.trim() || seen.has(token.trim())) continue;
      seen.add(token.trim());
      tokens.push(token.trim());
    }
  }
  return tokens;
}

async function tokensFor(db, ids, { roomId = '', kind = '' } = {}) {
  const tokens = [];
  const seen = new Set();
  const users = await db.collection('user').get();
  const activity = await activeDevices();
  const admins = await adminIdSet(db);
  const wanted = ids == null ? null : new Set([...ids].map(keyOf));
  for (const doc of users.docs) {
    const id = keyOf(doc.get('employee_id') || doc.id);
    const docId = keyOf(doc.id);
    if (wanted && !wanted.has(id) && !wanted.has(docId)) continue;
    const admin = admins.has(id) || admins.has(docId);
    if (!admin && !flagOn(doc.get('notify_enabled'))) continue;
    const sessions = freshSessions(activity, id === docId ? [id] : [id, docId]);
    const phoneOpen = sessions.some((session) => session.open === true && session.platform === 'phone');
    const softwareOpen = sessions.some((session) => session.open === true && session.platform === 'software');
    const send = chatTargets({
      chat: kind === 'chat',
      notifyMessages: admin || flagOn(doc.get('notify_messages')),
      roomIsOpen: roomOpen(sessions, roomId),
      phoneOpen,
      softwareOpen,
    });
    const fields = [];
    if (send.phone) fields.push('fcm_token');
    if (send.software) fields.push('fcm_token_software');
    for (const field of fields) {
      const token = doc.get(field);
      if (typeof token !== 'string' || !token.trim() || seen.has(token.trim())) continue;
      seen.add(token.trim());
      tokens.push(token.trim());
    }
  }
  return tokens;
}

const notificationUrl =
  'https://projects.thealphagency.com/apis/v1/send_notification';

function pushData({ title, body, kind, roomId = '' }) {
  return {
    type: String(kind || ''),
    kind: String(kind || ''),
    title: String(title || ''),
    body: String(body || ''),
    ...(roomId ? { room_id: String(roomId) } : {}),
  };
}

async function sendStudioPush(token, { title, body, kind, roomId = '', image = '' }) {
  const response = await fetch(notificationUrl, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({
      device_token: token,
      title,
      message: body,
      image,
      payload_data: pushData({ title, body, kind, roomId }),
      aps: 1,
    }),
  });
  const text = await response.text();
  if (!response.ok) {
    console.error(`Studio notification failed (${response.status}): ${text}`);
    return false;
  }
  try {
    const decoded = JSON.parse(text);
    if (decoded && decoded.error === true) {
      console.error(`Studio notification failed: ${decoded.message}`);
      return false;
    }
  } catch (_) {
    // A non-JSON success body still means the request was accepted.
  }
  console.log(`Studio notification accepted for …${token.slice(-6)}`);
  return true;
}

async function sendFcmPush(token, { title, body, kind, roomId = '', image = '' }) {
  const data = pushData({ title, body, kind, roomId });
  await getMessaging().send({
    token,
    notification: {
      title,
      body,
      ...(image ? { imageUrl: image } : {}),
    },
    data,
    android: {
      priority: 'high',
      ttl: 86400000,
      directBootOk: true,
      notification: {
        channelId: 'agency_messages',
        sound: 'default',
        priority: 'high',
        defaultSound: true,
        defaultVibrateTimings: true,
        visibility: 'public',
        clickAction: 'FLUTTER_NOTIFICATION_CLICK',
      },
    },
    apns: {
      headers: {
        'apns-priority': '10',
        'apns-push-type': 'alert',
        'apns-topic': 'com.thealphagency.wmt',
      },
      payload: {
        aps: {
          alert: { title, body },
          sound: 'default',
          badge: 1,
        },
      },
    },
  });
  console.log(`FCM notification accepted for …${token.slice(-6)}`);
  return true;
}

/// Sends a notification payload so a killed or background phone or Mac still shows the alert.
/// Gen2 functions run as the Compute service account, which cannot call FCM here,
/// so the studio API is the send path that has permission.
async function sendPush(tokens, { title, body, kind, roomId = '', image = '' }) {
  if (tokens.length === 0) return 0;
  const results = await Promise.all(
    tokens.map(async (token) => {
      try {
        if (await sendStudioPush(token, { title, body, kind, roomId, image })) {
          return true;
        }
      } catch (studioError) {
        console.error('Studio notification failed:', studioError);
      }
      try {
        return await sendFcmPush(token, { title, body, kind, roomId, image });
      } catch (error) {
        console.error('FCM notification failed:', error);
        return false;
      }
    }),
  );
  return results.filter(Boolean).length;
}

/// Sends a chat message to the people in that conversation, including when
/// their app is in the background or closed.
exports.notifyChatMessage = onValueCreated(
  {
    ref: '/chat/messages/{roomId}/{messageId}',
    instance: 'thealphaagency-1e87c-default-rtdb',
    region: 'asia-southeast1',
  },
  async (event) => {
    const message = event.data.val() || {};
    if (message.system === true || message.deleted === true) return;
    if (message.hidden_for_everyone === true) return;
    const roomId = event.params.roomId;
    const sender = keyOf(message.sender_id);
    const text = String(message.text || '').trim();
    const file = String(message.media_name || '').trim();
    const bodyText = text || file || (message.media_id ? 'Sent a file' : '');
    if (!bodyText) return;

    const rtdb = getDatabaseWithUrl(chatDatabaseUrl);
    const [channel, members, inbox] = await Promise.all([
      rtdb.ref(`chat/channels/${roomId}`).get(),
      rtdb.ref(`chat/rooms/${roomId}/members`).get(),
      rtdb.ref('chat/inbox').get(),
    ]);

    const recipients = new Set();
    let title = '';
    const channelData = channel.val();
    const memberData = members.val();
    const inboxData = inbox.val() || {};
    const isPrivate = memberData && typeof memberData === 'object';

    if (isPrivate) {
      for (const id of Object.keys(memberData)) recipients.add(keyOf(id));
      title = String(channelData?.name || memberDataName(inboxData, roomId) || 'Private channel');
    } else if (channel.exists() && !roomId.startsWith('dm_')) {
      const users = await getFirestore().collection('user').get();
      for (const doc of users.docs) recipients.add(keyOf(doc.get('employee_id') || doc.id));
      title = `# ${String(channelData?.name || roomId)}`;
    } else {
      for (const [person, rooms] of Object.entries(inboxData)) {
        if (rooms && typeof rooms === 'object' && rooms[roomId]) {
          recipients.add(keyOf(person));
          if (keyOf(person) !== sender) {
            title = String(rooms[roomId].peer_name || title);
          }
        }
      }
    }
    recipients.delete(sender);
    if (recipients.size === 0) return;
    const senderTokens = new Set(await deviceTokensFor(getFirestore(), [sender]));

    const senderName = String(message.sender_name || '').trim();
    const thread = String(message.thread_id || '').trim();
    if (!title) title = senderName || 'The Alpha Agency';
    if (thread) title = `${title} · thread`;
    const inChannel = isPrivate || (channel.exists() && !roomId.startsWith('dm_'));
    const body = inChannel && senderName ? `${senderName}: ${bodyText}` : bodyText;

    const tokens = (await tokensFor(getFirestore(), recipients, { roomId, kind: 'chat' }))
      .filter((token) => !senderTokens.has(token));
    const sent = await sendPush(tokens, {
      title: title.slice(0, 80),
      body: body.slice(0, 180),
      kind: 'chat',
      roomId,
    });
    console.log(`Chat push sent to ${sent} device(s) for ${roomId}`);
  },
);

function memberDataName(inboxData, roomId) {
  for (const rooms of Object.values(inboxData)) {
    if (rooms && rooms[roomId] && rooms[roomId].name) return rooms[roomId].name;
  }
  return '';
}

/// Sends admin alerts as push notifications, so they arrive when the app is
/// in the background or closed.
exports.notifyAdminAlert = onDocumentCreated(
  { document: 'admin_alert/{alertId}', region: 'asia-south2' },
  async (event) => {
    const data = event.data?.data() || {};
    const body = String(data.body || '').trim();
    if (!body) return;
    const db = getFirestore();
    const config = await db.doc('appconst/config').get();
    const adminIds = config.get('admin_ids');
    if (!Array.isArray(adminIds) || adminIds.length === 0) return;
    const from = keyOf(data.from_employee_id);
    const ids = adminIds.map(keyOf).filter((id) => id && id !== from);
    const tokens = await tokensFor(db, ids);
    const sent = await sendPush(tokens, {
      title: String(data.title || 'The Alpha Agency').trim() || 'The Alpha Agency',
      body: body.slice(0, 180),
      kind: 'admin_alert',
    });
    console.log(`Admin alert sent to ${sent} device(s)`);
  },
);

exports.notifyPunchIn = onCall({ region: 'asia-south2', invoker: 'public' }, async (request) => {
  const name = String(request.data?.name || '').trim().slice(0, 80);
  const time = String(request.data?.time || '').trim().slice(0, 20);
  const customTitle = String(request.data?.title || '').trim().slice(0, 40);
  const customBody = String(request.data?.body || '').trim().slice(0, 180);
  const employeeId = String(request.data?.employee_id || '').trim().toUpperCase();
  if (!name) {
    throw new HttpsError('invalid-argument', 'Name is required.');
  }

  const db = getFirestore();
  const config = await db.doc('appconst/config').get();
  const adminIds = config.get('admin_ids');
  if (!Array.isArray(adminIds) || adminIds.length === 0) return { sent: 0 };

  const tokens = [];
  const seen = new Set();
  for (const raw of adminIds) {
    const id = String(raw ?? '').trim();
    if (!id || id.toUpperCase() === employeeId) continue;
    for (const token of await tokensFor(db, [id])) {
      if (seen.has(token)) continue;
      seen.add(token);
      tokens.push(token);
    }
  }
  if (tokens.length === 0) return { sent: 0 };

  const body = customBody || (time ? `${name} punched in at ${time}.` : `${name} punched in.`);
  const title = customTitle || 'Punch in';
  const sent = await sendPush(tokens, { title, body, kind: 'punch' });
  return { sent };
});

function parseClock(value) {
  const match = String(value || '').trim().match(/^(\d{1,2}):(\d{2})/);
  if (!match) return null;
  const hour = Number(match[1]);
  const minute = Number(match[2]);
  if (hour > 23 || minute > 59) return null;
  return { hour, minute };
}

function parseBuffer(value) {
  if (value == null || value === '') return 0;
  const minutes = Number(value);
  if (!Number.isFinite(minutes)) return 0;
  return Math.max(0, Math.min(60, Math.round(minutes)));
}

function istClock(value) {
  const date = value instanceof Date ? value : new Date(value);
  if (Number.isNaN(date.getTime())) return null;
  const parts = Object.fromEntries(
    new Intl.DateTimeFormat('en-GB', {
      timeZone: 'Asia/Kolkata',
      hour: '2-digit',
      minute: '2-digit',
      second: '2-digit',
      hour12: false,
    })
      .formatToParts(date)
      .map((part) => [part.type, part.value]),
  );
  return {
    hour: Number(parts.hour),
    minute: Number(parts.minute),
    second: Number(parts.second),
  };
}

function punchInTooLate({ at, employeeId, start, bufferMinutes }) {
  const clock = istClock(at);
  if (!clock || !start) return false;
  const startMinutes = start.hour * 60 + start.minute;
  const closeMinutes =
    keyOf(employeeId) === 'AT01'
      ? startMinutes + 120
      : startMinutes + parseBuffer(bufferMinutes) + 15;
  const nowMinutes = clock.hour * 60 + clock.minute + clock.second / 60;
  return nowMinutes > closeMinutes;
}

function leadIdFor(departments, department) {
  const name = String(department || '').trim().toLowerCase();
  if (!name || !Array.isArray(departments)) return '';
  for (const item of departments) {
    if (!item || typeof item !== 'object') continue;
    if (String(item.name || '').trim().toLowerCase() === name) {
      return keyOf(item.lead_id);
    }
  }
  return '';
}

async function userDepartment(db, employeeId) {
  const id = keyOf(employeeId);
  if (!id) return '';
  const direct = await db.collection('user').doc(id).get();
  const fromDoc = String(direct.get('department') || '').trim();
  if (fromDoc) return fromDoc;
  const users = await db.collection('user').get();
  for (const doc of users.docs) {
    if (keyOf(doc.get('employee_id') || doc.id) === id) {
      return String(doc.get('department') || '').trim();
    }
  }
  return '';
}

/// After punch in closes, a blocked punch-in attempt notifies that person's
/// team lead and the admins.
exports.notifyLatePunch = onDocumentCreated(
  { document: 'late_punch/{requestId}', region: 'asia-south2' },
  async (event) => {
    const data = event.data?.data() || {};
    const employeeId = keyOf(data.employee_id);
    if (!employeeId) return;
    const db = getFirestore();
    const config = await db.doc('appconst/config').get();
    const timing = config.get('company_timing') || {};
    const start = parseClock(timing.start || timing.punch_in) || { hour: 10, minute: 0 };
    const buffer = timing.buffer ?? timing.buffer_minutes ?? config.get('buffer_minutes') ?? 0;
    const attempted = data.attempted_at || data.sent_at || new Date().toISOString();
    if (!punchInTooLate({ at: attempted, employeeId, start, bufferMinutes: buffer })) {
      return;
    }
    const adminIds = config.get('admin_ids');
    const department =
      String(data.department || '').trim() || (await userDepartment(db, employeeId));
    const leadId =
      leadIdFor(config.get('departments'), department) || keyOf(data.lead_id);
    const ids = new Set();
    if (Array.isArray(adminIds)) {
      for (const raw of adminIds) {
        const id = keyOf(raw);
        if (id && id !== employeeId) ids.add(id);
      }
    }
    if (leadId && leadId !== employeeId) ids.add(leadId);
    if (ids.size === 0) return;
    const name = String(data.name || employeeId).trim() || employeeId;
    const clock = istClock(attempted);
    const time = clock
      ? `${String(clock.hour).padStart(2, '0')}:${String(clock.minute).padStart(2, '0')}`
      : '';
    const body = String(data.body || '').trim() ||
      (time
        ? `${name} tried to punch in at ${time}. Punch in is closed.`
        : `${name} tried to punch in after punch in closed.`);
    const tokens = await tokensFor(db, [...ids]);
    const sent = await sendPush(tokens, {
      title: 'Late punch in',
      body: body.slice(0, 180),
      kind: 'late_punch',
    });
    console.log(`Late punch alert sent to ${sent} device(s) for ${employeeId}`);
  },
);

/// Sends task, leave, mention, comment, and activity pushes, including when
/// the phone or Mac app is killed.
exports.notifyPushOutbox = onDocumentCreated(
  { document: 'push_outbox/{pushId}', region: 'asia-south2' },
  async (event) => {
    const data = event.data?.data() || {};
    const title = String(data.title || 'The Alpha Agency').trim() || 'The Alpha Agency';
    const body = String(data.body || data.message || '').trim();
    if (!body && !title) return;
    const kind = String(data.kind || data.type || 'activity').trim() || 'activity';
    const roomId = String(data.room_id || '').trim();
    const except = keyOf(data.except);
    const rawIds = data.employee_ids;
    const ids = Array.isArray(rawIds)
      ? rawIds.map(keyOf).filter((id) => id && id !== except)
      : null;
    const db = getFirestore();
    let tokens = await tokensFor(db, ids, { roomId, kind });
    if (except) {
      const skipSet = new Set(await deviceTokensFor(db, [except]));
      tokens = tokens.filter((token) => !skipSet.has(token));
    }
    console.log(`Outbox tokens ${tokens.length} for ${kind}`);
    const sent = await sendPush(tokens, {
      title: title.slice(0, 80),
      body: (body || title).slice(0, 180),
      kind,
      roomId,
      image: String(data.image || ''),
    });
    console.log(`Outbox push sent to ${sent} device(s) for ${kind}`);
  },
);

/** Closes music rooms that nobody is listening in. */
exports.closeEmptyMusicRooms = onSchedule(
  { schedule: 'every 2 hours', region: 'asia-southeast1' },
  async () => {
    const db = getDatabaseWithUrl(chatDatabaseUrl);
    const musicClosed = await closeEmptyRooms(db.ref('music/rooms'), Date.now());
    const videoClosed = await closeEmptyRooms(db.ref('video/rooms'), Date.now());
    console.log(
      `Closed ${musicClosed} empty music room(s) and ${videoClosed} empty video room(s)`,
    );
  },
);

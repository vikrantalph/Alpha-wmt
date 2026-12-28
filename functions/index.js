const { onCall, HttpsError } = require('firebase-functions/v2/https');
const { initializeApp } = require('firebase-admin/app');
const { getFirestore } = require('firebase-admin/firestore');
const { getDatabase } = require('firebase-admin/database');
const { onValueCreated } = require('firebase-functions/v2/database');
const { onDocumentCreated } = require('firebase-functions/v2/firestore');

initializeApp();

const chatDatabaseUrl =
  'https://thealphaagency-1e87c-default-rtdb.asia-southeast1.firebasedatabase.app';

function keyOf(id) {
  return String(id ?? '').trim().toUpperCase().replace(/[.$#[\]/]/g, '_');
}

async function activeDevices() {
  try {
    const snap = await getDatabase(chatDatabaseUrl).ref('chat/active_devices').get();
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
      session.platform === 'software' &&
      session.open === true &&
      String(session.open_room || '') === room,
  );
}

function chatTargets({ chat, notifyMessages, roomIsOpen, phoneOpen, softwareOpen }) {
  if (chat && roomIsOpen) return { phone: false, software: false };
  let phone = !softwareOpen || phoneOpen;
  const software = !phoneOpen || softwareOpen;
  if (chat && !notifyMessages) phone = false;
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
      if (typeof session.at !== 'number' || now - session.at > 3 * 60 * 1000) continue;
      sessions.push(session);
    }
  }
  return sessions;
}

async function tokensFor(db, ids, { roomId = '', kind = '' } = {}) {
  const tokens = [];
  const seen = new Set();
  const users = await db.collection('user').get();
  const activity = await activeDevices();
  const wanted = ids == null ? null : new Set([...ids].map(keyOf));
  for (const doc of users.docs) {
    const id = keyOf(doc.get('employee_id') || doc.id);
    const docId = keyOf(doc.id);
    if (wanted && !wanted.has(id) && !wanted.has(docId)) continue;
    if (!flagOn(doc.get('notify_enabled'))) continue;
    const sessions = freshSessions(activity, id === docId ? [id] : [id, docId]);
    const phoneOpen = sessions.some((session) => session.open === true && session.platform === 'phone');
    const softwareOpen = sessions.some((session) => session.open === true && session.platform === 'software');
    const send = chatTargets({
      chat: kind === 'chat',
      notifyMessages: flagOn(doc.get('notify_messages')),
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

/// Sends one notification per device token through the studio API.
async function sendPush(tokens, { title, body, kind, roomId = '', image = '' }) {
  if (tokens.length === 0) return 0;
  const results = await Promise.all(
    tokens.map(async (token) => {
      try {
        const response = await fetch(notificationUrl, {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            device_token: token,
            title,
            message: body,
            image,
            payload_data: {
              type: kind,
              kind,
              title,
              body,
              ...(roomId ? { room_id: roomId } : {}),
            },
            aps: 1,
          }),
        });
        const text = await response.text();
        if (!response.ok) {
          console.error(`Notification failed (${response.status}): ${text}`);
          return false;
        }
        try {
          const decoded = JSON.parse(text);
          if (decoded && decoded.error === true) {
            console.error(`Notification failed: ${decoded.message}`);
            return false;
          }
        } catch (_) {
          // A non-JSON success body still means the request was accepted.
        }
        return true;
      } catch (error) {
        console.error('Notification failed:', error);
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

    const rtdb = getDatabase(chatDatabaseUrl);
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

    const senderName = String(message.sender_name || '').trim();
    const thread = String(message.thread_id || '').trim();
    if (!title) title = senderName || 'The Alpha Agency';
    if (thread) title = `${title} · thread`;
    const inChannel = isPrivate || (channel.exists() && !roomId.startsWith('dm_'));
    const body = inChannel && senderName ? `${senderName}: ${bodyText}` : bodyText;

    const tokens = await tokensFor(getFirestore(), recipients, { roomId, kind: 'chat' });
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
    await sendPush(tokens, {
      title: String(data.title || 'The Alpha Agency').trim() || 'The Alpha Agency',
      body: body.slice(0, 180),
      kind: 'admin_alert',
    });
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

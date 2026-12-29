// Matches roomStaleMs in lib/domain/models/music.dart.
const STALE_MS = 3 * 60 * 1000;
// A room this new may still be filling in.
const GRACE_MS = 5 * 60 * 1000;

function isEmptyMusicRoom(room, now) {
  if (!room || typeof room !== 'object') return true;
  if (now - Number(room.created_at || 0) < GRACE_MS) return false;
  if (!room.name) return true;
  return !Object.values(room.members || {}).some(
    (member) => member && now - Number(member.seen || 0) <= STALE_MS,
  );
}

/** Deletes every room nobody is listening in. Returns how many closed. */
async function closeEmptyRooms(roomsRef, now) {
  const rooms = (await roomsRef.get()).val() || {};
  let closed = 0;
  for (const [id, room] of Object.entries(rooms)) {
    if (!isEmptyMusicRoom(room, now)) continue;
    // Check again inside a transaction in case someone just joined.
    const result = await roomsRef.child(id).transaction((current) => {
      if (current === null) return null;
      return isEmptyMusicRoom(current, now) ? null : undefined;
    });
    if (result.committed) closed += 1;
  }
  return closed;
}

module.exports = { isEmptyMusicRoom, closeEmptyRooms };

const test = require('node:test');
const assert = require('node:assert');
const { isEmptyMusicRoom, closeEmptyRooms } = require('./music_rooms');

const now = 10_000_000;
const old = now - 3_600_000;

test('only rooms without active listeners are empty', () => {
  assert.equal(isEmptyMusicRoom({ name: 'A', created_at: old }, now), true);
  assert.equal(
    isEmptyMusicRoom(
      { name: 'A', created_at: old, members: { X: { seen: old } } },
      now,
    ),
    true,
  );
  assert.equal(
    isEmptyMusicRoom(
      { name: 'A', created_at: old, members: { X: { seen: now - 30_000 } } },
      now,
    ),
    false,
  );
  assert.equal(isEmptyMusicRoom({ name: 'A', created_at: now }, now), false);
});

test('cleanup removes empty rooms and keeps busy ones', async () => {
  const rooms = {
    a: { name: 'A', created_at: old },
    b: { name: 'B', created_at: old, members: { X: { seen: now } } },
  };
  const ref = {
    get: async () => ({ val: () => ({ ...rooms }) }),
    child: (id) => ({
      transaction: async (change) => {
        const next = change(rooms[id]);
        if (next === undefined) return { committed: false };
        delete rooms[id];
        return { committed: true };
      },
    }),
  };
  assert.equal(await closeEmptyRooms(ref, now), 1);
  assert.deepEqual(Object.keys(rooms), ['b']);
});

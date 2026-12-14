-- 3 Curated Map Presets (Sector A/B/C for Solo & Co-op) + Layout Builders

local MapsMod: any = {}
local OPS: any = {}
local COOP: any = {}

local _CELL = 3
local WALLH = 3.0
local FLOOR_H = 3.6

local function v3(x: number, y: number, z: number): { x: number, y: number, z: number }
    return { x = x, y = y, z = z }
end

function MapsMod.bind(ops: any, coop: any)
    OPS = ops
    COOP = coop
end

MapsMod.NAMES_SOLO = {
    "SECTOR A: ARCHIVE WING",
    "SECTOR B: REWIRED ANNEX",
    "SECTOR C: LOCKDOWN LAB",
}
MapsMod.NAMES_COOP = {
    "SECTOR A: FACILITY CORE",
    "SECTOR B: SPLIT CONDUIT",
    "SECTOR C: CONTAINMENT RING",
}

local PRESETS: { [string]: any } = {
    solo_2 = {
        spawn1 = { 4.5, 0, 10.5 },
        wsDoorPos = { 34.5, FLOOR_H + 1.3, 10.5 }, wsHoriz = true,
        closetPos = { 18.85, FLOOR_H + 1.1, 21.0 },
        safePos = { 21.0, FLOOR_H + 0.55, 4.02 },
        mon1 = { 37.5, 0, 7.5, 31.5, 0, 7.5 },
        f1Rooms = {
            { 1, 1, 3, 5 }, { 5, 1, 9, 2 }, { 5, 4, 8, 6 },
            { 5, 8, 9, 8 }, { 10, 1, 13, 4 }, { 10, 6, 13, 8 },
        },
        f1Doors = { { 4, 1 }, { 4, 5 }, { 6, 3 }, { 7, 7 }, { 9, 2 }, { 9, 6 }, { 11, 5 }, { 14, 7 } },
        f2Rooms = { { 10, 4, 13, 8 }, { 10, 1, 13, 2 }, { 6, 1, 8, 3 }, { 6, 5, 8, 8 } },
        f2Doors = { { 14, 5 }, { 11, 3 }, { 9, 2 }, { 9, 6 }, { 7, 4 }, { 12, 9 } },
        pillars1 = { { 2, 2 }, { 8, 1 }, { 6, 5 }, { 11, 2 }, { 12, 7 } },
        pillars2 = { { 11, 6 }, { 12, 5 }, { 11, 1 }, { 7, 2 }, { 7, 6 } },
        brSpecs = {
            { 7.5,  1.2, 3.04,  0 },
            { 22.5, 1.2, 8.96,  math.pi },
            { 41.96, 1.2, 7.5,  -math.pi * 0.5 },
            { 22.5, 1.2, 26.96, math.pi },
        },
        intDoors = { { 28.5, 19.5, false }, { 22.5, 13.5, true }, { 28.5, 7.5, false } },
        pipeLeaks = {
            { 22.5, 0, 6.0, true, 1, 0.10, 0.08 },
            { 36.0, 0, 10.5, false, 1, -0.10, 0.08 },
            { 21.0, FLOOR_H, 19.5, true, 2, 0.08, -0.10 },
        },
        lockers = {
            { 3.6, 15.0, 1, 0, 1 }, { 15.6, 7.5, 1, 0, 1 }, { 26.4, 16.5, 0, 0, 1 },
            { 29.4, 25.5, 0, 0, 1 }, { 41.4, 12.0, 0, 0, 1 }, { 31.5, 26.4, 2, 0, 1 },
            { 41.4, 22.5, 0, FLOOR_H, 2 }, { 30.6, 4.5, 1, FLOOR_H, 2 },
            { 26.4, 7.5, 0, FLOOR_H, 2 }, { 26.4, 25.5, 0, FLOOR_H, 2 },
        },
        benches = {
            { 7.5, 12.5, true, 0, 1, false }, { 24.0, 6.0, true, 0, 1, false },
            { 21.0, 16.5, true, 0, 1, false }, { 36.0, 10.5, true, 0, 1, false },
            { 36.0, 22.5, true, 0, 1, false },
            { 34.5, 23.0, true, FLOOR_H, 2, false }, { 23.5, 21.0, true, FLOOR_H, 2, true },
            { 37.5, 7.2, true, FLOOR_H, 2, false },
        },
        desks = {
            { 5.5, 5.0, true, 0, 1 }, { 20.5, 4.8, true, 0, 1 }, { 35.5, 5.2, true, 0, 1 },
            { 38.5, 5.2, true, FLOOR_H, 2 }, { 24.8, 6.2, true, FLOOR_H, 2 }, { 22.5, 16.5, true, FLOOR_H, 2 },
        },
        shelves = {
            { 10.5, 16.5, true, 0, 1 }, { 16.5, 19.2, true, 0, 1 }, { 39.8, 25.2, true, 0, 1 },
            { 39.2, 16.5, true, FLOOR_H, 2 }, { 32.5, 4.8, true, FLOOR_H, 2 }, { 25.2, 24.8, true, FLOOR_H, 2 },
        },
        itemSpotsF1 = {
            { x = 5.5,  z = 5.0,  desk = true },
            { x = 10.5, z = 16.5, desk = false },
            { x = 20.5, z = 4.8,  desk = true },
            { x = 16.5, z = 19.2, desk = false },
            { x = 35.5, z = 5.2,  desk = true },
            { x = 39.8, z = 25.2, desk = false },
        },
        itemSpotsF2 = {
            { x = 39.2, z = 16.5, desk = false },
            { x = 38.5, z = 5.2,  desk = true },
            { x = 32.5, z = 4.8,  desk = false },
            { x = 24.8, z = 6.2,  desk = true },
            { x = 25.2, z = 24.8, desk = false },
            { x = 22.5, z = 16.5, desk = true },
        },
        clutterDesks = {
            { 5.5, 5.0, 0, 1, 1 }, { 20.5, 4.8, 0, 1, 2 }, { 35.5, 5.2, 0, 1, 3 },
            { 24.8, 6.2, FLOOR_H, 2, 4 }, { 38.5, 5.2, FLOOR_H, 2, 5 },
        },
        notes = {
            { kind = "LEDGER BOOK", title = "ANNEX SHIFT LEDGER", half = "A", x = 5.5, y = 0.85, z = 5.0, fl = 1, wall = false,
              msg = "First two safe keypad digits:  [ %s _ _ ]. Check the NE control desk for the tail." },
            { kind = "WALL WRITING", title = "SCRATCHED ON CONCRETE", half = "B", x = 41.88, y = 1.42, z = 10.5, fl = 1, wall = true,
              msg = "Chalked near the breaker relay:  \"LAST TWO: _ _ %s\"" },
            { kind = "CLIPBOARD", title = "SECTOR B ROUTING MEMO", half = "", x = 20.5, y = 0.85, z = 4.8, fl = 1, wall = false,
              msg = "Throw all 4 breakers across the Wing to power the Stairwell Door at SE." },
            { kind = "CHALK NOTE", title = "STUDY DESK NOTE", half = "", x = 24.8, y = FLOOR_H + 0.85, z = 6.2, fl = 2, wall = false,
              msg = "Boarded closet holds the Safe Key. Workshop door needs Bolt Cutters." },
        },
        puddles1 = { { 19.5, 16.5 }, { 34.5, 10.5 }, { 25.5, 25.5 } },
        boards1  = { { 13.5, 4.5 }, { 13.5, 16.5 }, { 34.5, 19.5 } },
        puddles2 = { { 34.5, 19.5 }, { 22.5, 22.5 } },
        boards2  = { { 28.5, 19.5 }, { 22.5, 13.5 } },
        holes1   = { { 19.5, 7.5 }, { 34.5, 10.5 }, { 31.5, 22.5 } },
        holes2   = { { 34.5, 19.5 }, { 22.5, 7.5 } },
    },

    solo_3 = {
        spawn1 = { 7.5, 0, 22.5 },
        wsDoorPos = { 37.5, FLOOR_H + 1.3, 13.5 }, wsHoriz = true,
        closetPos = { 18.85, FLOOR_H + 1.1, 22.5 },
        safePos = { 22.5, FLOOR_H + 0.55, 4.02 },
        mon1 = { 37.5, 0, 7.5, 34.5, 0, 7.5 },
        f1Rooms = {
            { 1, 1, 4, 2 }, { 1, 4, 4, 8 }, { 6, 1, 9, 4 },
            { 6, 6, 9, 8 }, { 11, 1, 13, 3 }, { 11, 5, 13, 8 },
        },
        f1Doors = { { 3, 3 }, { 5, 2 }, { 5, 7 }, { 7, 5 }, { 10, 2 }, { 10, 7 }, { 12, 4 }, { 14, 7 } },
        f2Rooms = { { 10, 5, 13, 8 }, { 10, 1, 13, 3 }, { 6, 1, 8, 2 }, { 6, 4, 8, 8 } },
        f2Doors = { { 14, 5 }, { 12, 4 }, { 9, 2 }, { 9, 6 }, { 7, 3 }, { 12, 9 } },
        pillars1 = { { 2, 1 }, { 2, 6 }, { 7, 2 }, { 8, 7 }, { 12, 2 }, { 12, 6 } },
        pillars2 = { { 11, 6 }, { 12, 7 }, { 11, 2 }, { 7, 6 } },
        brSpecs = {
            { 3.04,  1.2, 6.0,  math.pi * 0.5 },
            { 24.0,  1.2, 3.04, 0 },
            { 14.96, 1.2, 18.0, -math.pi * 0.5 },
            { 41.96, 1.2, 7.5,  -math.pi * 0.5 },
        },
        intDoors = { { 28.5, 19.5, false }, { 28.5, 7.5, false }, { 22.5, 10.5, true } },
        pipeLeaks = {
            { 10.5, 0, 16.5, false, 1, 0.10, 0.08 },
            { 22.5, 0, 10.5, true, 1, -0.08, 0.10 },
            { 37.5, FLOOR_H, 19.5, true, 2, -0.08, 0.10 },
        },
        lockers = {
            { 14.4, 4.5, 0, 0, 1 }, { 3.6, 16.5, 1, 0, 1 }, { 28.5, 3.6, 3, 0, 1 },
            { 28.5, 26.4, 2, 0, 1 }, { 41.4, 25.5, 0, 0, 1 }, { 34.5, 15.6, 3, 0, 1 },
            { 41.4, 22.5, 0, FLOOR_H, 2 }, { 30.6, 7.0, 1, FLOOR_H, 2 },
            { 26.4, 7.5, 0, FLOOR_H, 2 }, { 26.4, 25.5, 0, FLOOR_H, 2 },
        },
        benches = {
            { 10.5, 6.0, true, 0, 1, false }, { 10.5, 16.5, true, 0, 1, false },
            { 24.5, 12.0, true, 0, 1, false }, { 22.5, 22.5, true, 0, 1, false },
            { 37.5, 21.0, true, 0, 1, false },
            { 34.5, 23.0, true, FLOOR_H, 2, false }, { 23.5, 18.0, true, FLOOR_H, 2, true },
            { 38.2, 7.5, true, FLOOR_H, 2, false },
        },
        desks = {
            { 5.5, 5.2, true, 0, 1 }, { 19.5, 4.8, true, 0, 1 }, { 36.5, 5.2, true, 0, 1 },
            { 39.2, 5.0, true, FLOOR_H, 2 }, { 25.2, 5.0, true, FLOOR_H, 2 }, { 23.5, 24.5, true, FLOOR_H, 2 },
        },
        shelves = {
            { 5.2, 13.5, true, 0, 1 }, { 20.5, 25.2, true, 0, 1 }, { 34.8, 25.2, true, 0, 1 },
            { 39.2, 16.6, true, FLOOR_H, 2 }, { 32.5, 4.5, true, FLOOR_H, 2 }, { 19.5, 14.2, true, FLOOR_H, 2 },
        },
        itemSpotsF1 = {
            { x = 5.5,  z = 5.2,  desk = true },
            { x = 5.2,  z = 13.5, desk = false },
            { x = 19.5, z = 4.8,  desk = true },
            { x = 20.5, z = 25.2, desk = false },
            { x = 36.5, z = 5.2,  desk = true },
            { x = 34.8, z = 25.2, desk = false },
        },
        itemSpotsF2 = {
            { x = 39.2, z = 16.6, desk = false },
            { x = 39.2, z = 5.0,  desk = true },
            { x = 32.5, z = 4.5,  desk = false },
            { x = 25.2, z = 5.0,  desk = true },
            { x = 19.5, z = 14.2, desk = false },
            { x = 23.5, z = 24.5, desk = true },
        },
        clutterDesks = {
            { 5.5, 5.2, 0, 1, 1 }, { 19.5, 4.8, 0, 1, 2 }, { 36.5, 5.2, 0, 1, 3 },
            { 25.2, 5.0, FLOOR_H, 2, 4 }, { 39.2, 5.0, FLOOR_H, 2, 5 },
        },
        notes = {
            { kind = "LEDGER BOOK", title = "LAB CONTAINMENT LEDGER", half = "A", x = 5.5, y = 0.85, z = 5.2, fl = 1, wall = false,
              msg = "First two keypad digits:  [ %s _ _ ]. Check the NE storage bulkhead for the tail." },
            { kind = "WALL WRITING", title = "ETECED IN PLASTER", half = "B", x = 41.88, y = 1.42, z = 19.5, fl = 1, wall = true,
              msg = "Scratched beside Turbine conduit:  \"LAST TWO: _ _ %s\"" },
            { kind = "CLIPBOARD", title = "SECTOR C SECURITY LOG", half = "", x = 19.5, y = 0.85, z = 4.8, fl = 1, wall = false,
              msg = "Four grid breakers lock the Stairwell Door at SE. Watch the East corridor split." },
            { kind = "CHALK NOTE", title = "STUDY WALL NOTE", half = "", x = 25.2, y = FLOOR_H + 0.85, z = 5.0, fl = 2, wall = false,
              msg = "Boarded closet holds the Safe Key; chains guard the crowbar workshop." },
        },
        puddles1 = { { 10.5, 19.5 }, { 22.5, 7.5 }, { 34.5, 19.5 } },
        boards1  = { { 10.5, 10.5 }, { 22.5, 16.5 }, { 37.5, 13.5 } },
        puddles2 = { { 34.5, 22.5 }, { 22.5, 16.5 } },
        boards2  = { { 28.5, 19.5 }, { 37.5, 16.5 } },
        holes1   = { { 22.5, 7.5 }, { 34.5, 19.5 } },
        holes2   = { { 34.5, 19.5 }, { 25.5, 19.5 } },
    },

    coop_2 = {
        spawn1 = { 6.5, 0, 27.0 }, spawn2 = { 8.5, 0, 28.5 },
        wsDoorPos = { 46.5, FLOOR_H + 1.3, 10.5 }, wsHoriz = true,
        closetPos = { 3.85, FLOOR_H + 1.1, 21.0 },
        safePos = { 5.0, FLOOR_H + 0.55, 4.02 },
        raidBtns = {
            { 9.0,  1.25, 3.08 },
            { 22.5, 1.25, 12.08 },
            { 42.0, 1.25, 23.92 },
            { 49.5, 1.25, 11.92 },
        },
        raidMonitor = { 28.5, 1.25, 32.88 },
        mon1 = { 51.0, 0, 21.0, 51.0, 0, 16.5 },
        mon2Tgt = { 43.5, 0, 7.5 },
        f1Rooms = {
            { 1, 1, 4, 5 }, { 1, 7, 4, 10 }, { 6, 1, 11, 2 },
            { 6, 4, 10, 6 }, { 6, 8, 11, 10 }, { 12, 5, 14, 7 },
            { 13, 1, 17, 3 }, { 16, 5, 17, 7 }, { 13, 9, 17, 10 },
        },
        f1Doors = {
            { 2, 6 }, { 5, 2 }, { 5, 9 }, { 8, 3 }, { 8, 7 }, { 11, 5 },
            { 12, 2 }, { 13, 4 }, { 13, 8 }, { 12, 9 }, { 15, 6 }, { 16, 4 }, { 16, 8 }, { 18, 2 },
        },
        f2Rooms = {
            { 14, 4, 17, 9 }, { 13, 1, 17, 2 }, { 7, 1, 11, 3 },
            { 1, 1, 5, 3 }, { 1, 5, 5, 9 }, { 7, 5, 12, 10 },
        },
        f2Doors = { { 18, 5 }, { 15, 3 }, { 13, 6 }, { 12, 2 }, { 9, 4 }, { 6, 2 }, { 3, 4 }, { 6, 7 }, { 9, 11 } },
        pillars1 = { { 2, 2 }, { 2, 8 }, { 7, 1 }, { 7, 5 }, { 13, 6 }, { 15, 2 }, { 15, 9 } },
        pillars2 = { { 15, 5 }, { 16, 7 }, { 9, 2 }, { 3, 2 }, { 3, 7 }, { 9, 7 } },
        brSpecs = {
            { 3.04,  1.2, 9.0,   math.pi * 0.5 },
            { 3.04,  1.2, 27.0,  math.pi * 0.5 },
            { 25.5,  1.2, 3.04,  0 },
            { 25.5,  1.2, 32.96, math.pi },
            { 45.0,  1.2, 3.04,  0 },
            { 53.96, 1.2, 28.5,  -math.pi * 0.5 },
        },
        intDoors = { { 40.5, 19.5, false }, { 25.5, 22.5, true }, { 16.5, 7.5, false }, { 19.5, 22.5, false } },
        pipeLeaks = {
            { 25.5, 0, 7.5, true, 1, 0.10, 0.08 },
            { 25.5, 0, 16.5, true, 1, -0.10, 0.06 },
            { 46.5, FLOOR_H, 16.5, true, 2, -0.08, -0.10 },
        },
        lockers = {
            { 3.6, 13.5, 1, 0, 1 }, { 3.6, 22.5, 1, 0, 1 }, { 19.5, 3.6, 3, 0, 1 },
            { 29.4, 16.5, 0, 0, 1 }, { 40.5, 15.6, 3, 0, 1 }, { 53.4, 19.5, 0, 0, 1 },
            { 52.0, 29.4, 2, 0, 1 }, { 51.0, 3.6, 3, 0, 1 }, { 22.5, 32.4, 2, 0, 1 },
            { 53.4, 22.5, 0, FLOOR_H, 2 }, { 34.5, 3.6, 3, FLOOR_H, 2 },
            { 3.6, 7.5, 1, FLOOR_H, 2 }, { 21.6, 22.5, 1, FLOOR_H, 2 }, { 17.4, 25.5, 0, FLOOR_H, 2 },
        },
        benches = {
            { 10.5, 10.5, true, 0, 1, false }, { 25.5, 15.5, true, 0, 1, false },
            { 34.5, 5.2, true, 0, 1, false }, { 46.5, 7.5, true, 0, 1, false },
            { 46.5, 29.2, true, 0, 1, false },
            { 46.5, 20.5, true, FLOOR_H, 2, false }, { 28.5, 6.2, true, FLOOR_H, 2, true },
            { 10.5, 22.5, true, FLOOR_H, 2, false }, { 10.5, 7.5, true, FLOOR_H, 2, false },
        },
        desks = {
            { 5.2, 5.2, true, 0, 1 }, { 20.5, 19.5, true, 0, 1 }, { 39.5, 19.5, false, 0, 1 },
            { 32.5, 5.0, true, 0, 1 }, { 16.5, 6.2, true, 0, 1 },
            { 50.8, 5.2, true, FLOOR_H, 2 }, { 13.5, 5.2, true, FLOOR_H, 2 },
            { 49.5, 16.5, true, FLOOR_H, 2 }, { 32.5, 5.0, true, FLOOR_H, 2 },
        },
        shelves = {
            { 5.2, 23.0, false, 0, 1 }, { 43.2, 30.2, true, 0, 1 },
            { 5.2, 24.5, true, FLOOR_H, 2 }, { 32.5, 20.5, true, FLOOR_H, 2 },
        },
        itemSpotsF1 = {
            { x = 5.2,  z = 5.2,  desk = true },
            { x = 20.5, z = 19.5, desk = true },
            { x = 39.5, z = 19.5, desk = true },
            { x = 32.5, z = 5.0,  desk = true },
            { x = 5.2,  z = 23.0, desk = false },
            { x = 43.2, z = 30.2, desk = false },
        },
        itemSpotsF2 = {
            { x = 50.8, z = 5.2,  desk = true },
            { x = 5.2,  z = 24.5, desk = false },
            { x = 13.5, z = 5.2,  desk = true },
            { x = 32.5, z = 20.5, desk = false },
            { x = 49.5, z = 16.5, desk = true },
            { x = 32.5, z = 5.0,  desk = true },
        },
        clutterDesks = {
            { 5.2, 5.2, 0, 1, 1 }, { 20.5, 19.5, 0, 1, 2 }, { 32.5, 5.0, 0, 1, 3 },
            { 13.5, 5.2, FLOOR_H, 2, 4 }, { 49.5, 16.5, FLOOR_H, 2, 5 },
        },
        notes = {
            { kind = "LEDGER BOOK", title = "SPLIT CONDUIT LOG", half = "A", x = 5.2, y = 0.85, z = 5.2, fl = 1, wall = false,
              msg = "First two safe digits:  [ %s _ _ ]. Maintenance left the rest near the S Cistern monitor." },
            { kind = "WALL WRITING", title = "CHALKED BY CISTERN", half = "B", x = 31.5, y = 1.42, z = 32.88, fl = 1, wall = true,
              msg = "Smeared beside Security Monitor:  \"LAST TWO: _ _ %s\"" },
            { kind = "CLIPBOARD", title = "REACTOR RAID BRIEF", half = "", x = 20.5, y = 0.85, z = 19.5, fl = 1, wall = false,
              msg = "Watch South Cistern Monitor after 6 breakers; press #1-#4 in live order." },
            { kind = "CHALK NOTE", title = "DORMITORY WALL NOTE", half = "", x = 21.6, y = FLOOR_H + 1.45, z = 7.08, fl = 2, wall = true,
              msg = "Boarded closet on West wall holds Safe Key. Workshop chains need Bolt Cutters." },
        },
        puddles1 = { { 10.5, 28.5 }, { 25.5, 7.5 }, { 40.5, 22.5 } },
        boards1  = { { 19.5, 7.5 }, { 25.5, 16.5 }, { 49.5, 7.5 } },
        puddles2 = { { 46.5, 16.5 }, { 28.5, 19.5 }, { 10.5, 19.5 } },
        boards2  = { { 31.5, 25.5 }, { 25.5, 7.5 }, { 10.5, 16.5 } },
        holes1   = { { 7.5, 28.5 }, { 22.5, 16.5 }, { 49.5, 7.5 } },
        holes2   = { { 46.5, 16.5 }, { 13.5, 19.5 } },
    },

    coop_3 = {
        spawn1 = { 6.5, 0, 27.0 }, spawn2 = { 8.5, 0, 28.5 },
        wsDoorPos = { 49.5, FLOOR_H + 1.3, 10.5 }, wsHoriz = true,
        closetPos = { 3.85, FLOOR_H + 1.1, 21.0 },
        safePos = { 7.5, FLOOR_H + 0.55, 4.02 },
        raidBtns = {
            { 9.0,  1.25, 3.08 },
            { 27.0, 1.25, 3.08 },
            { 49.5, 1.25, 11.92 },
            { 45.0, 1.25, 29.92 },
        },
        raidMonitor = { 22.5, 1.25, 32.88 },
        mon1 = { 46.5, 0, 22.5, 40.5, 0, 22.5 },
        mon2Tgt = { 40.5, 0, 7.5 },
        f1Rooms = {
            { 1, 5, 4, 10 }, { 1, 1, 4, 3 }, { 6, 1, 10, 4 },
            { 6, 6, 10, 10 }, { 12, 1, 17, 3 }, { 12, 5, 17, 9 },
        },
        f1Doors = { { 2, 4 }, { 5, 2 }, { 5, 8 }, { 8, 5 }, { 11, 2 }, { 14, 4 }, { 11, 7 }, { 11, 9 }, { 18, 2 } },
        f2Rooms = {
            { 13, 4, 17, 8 }, { 13, 1, 17, 2 }, { 8, 1, 11, 4 },
            { 1, 1, 6, 3 }, { 1, 5, 5, 9 }, { 7, 6, 11, 10 },
        },
        f2Doors = { { 18, 5 }, { 16, 3 }, { 12, 6 }, { 12, 2 }, { 9, 5 }, { 7, 2 }, { 3, 4 }, { 6, 7 }, { 9, 11 } },
        pillars1 = { { 2, 7 }, { 2, 2 }, { 7, 2 }, { 9, 2 }, { 7, 8 }, { 9, 8 }, { 14, 2 }, { 14, 7 }, { 16, 7 } },
        pillars2 = { { 15, 6 }, { 16, 5 }, { 9, 2 }, { 3, 2 }, { 3, 7 }, { 9, 8 } },
        brSpecs = {
            { 3.04,  1.2, 6.0,   math.pi * 0.5 },
            { 3.04,  1.2, 24.0,  math.pi * 0.5 },
            { 22.5,  1.2, 3.04,  0 },
            { 25.5,  1.2, 32.96, math.pi },
            { 45.0,  1.2, 3.04,  0 },
            { 53.96, 1.2, 22.5,  -math.pi * 0.5 },
        },
        intDoors = { { 37.5, 16.5, false }, { 28.5, 22.5, true }, { 19.5, 7.5, false }, { 19.5, 22.5, false } },
        pipeLeaks = {
            { 25.5, 0, 10.5, true, 1, 0.10, 0.08 },
            { 43.5, 0, 22.5, true, 1, -0.10, 0.06 },
            { 43.5, FLOOR_H, 16.5, true, 2, -0.08, -0.10 },
        },
        lockers = {
            { 3.6, 27.0, 1, 0, 1 }, { 3.6, 10.5, 1, 0, 1 }, { 19.5, 3.6, 3, 0, 1 },
            { 31.5, 18.6, 3, 0, 1 }, { 53.4, 25.5, 0, 0, 1 }, { 51.0, 3.6, 3, 0, 1 },
            { 25.5, 32.4, 2, 0, 1 }, { 36.6, 27.0, 1, 0, 1 },
            { 53.4, 19.5, 0, FLOOR_H, 2 }, { 31.5, 3.6, 3, FLOOR_H, 2 },
            { 3.6, 9.0, 1, FLOOR_H, 2 }, { 21.6, 22.5, 1, FLOOR_H, 2 }, { 16.5, 27.0, 0, FLOOR_H, 2 },
        },
        benches = {
            { 10.5, 20.5, true, 0, 1, false }, { 24.0, 10.5, true, 0, 1, false },
            { 24.0, 24.5, true, 0, 1, false }, { 46.5, 7.5, true, 0, 1, false },
            { 46.5, 22.5, true, 0, 1, false },
            { 43.5, 19.5, true, FLOOR_H, 2, false }, { 28.5, 7.5, true, FLOOR_H, 2, true },
            { 10.5, 22.5, true, FLOOR_H, 2, false }, { 10.5, 10.0, true, FLOOR_H, 2, false },
        },
        desks = {
            { 5.5, 5.2, true, 0, 1 }, { 22.5, 12.2, true, 0, 1 }, { 40.5, 26.5, false, 0, 1 },
            { 31.5, 5.2, true, 0, 1 }, { 19.5, 30.2, true, 0, 1 },
            { 50.8, 5.2, true, FLOOR_H, 2 }, { 14.5, 5.2, true, FLOOR_H, 2 },
            { 49.5, 14.2, true, FLOOR_H, 2 }, { 28.5, 5.2, true, FLOOR_H, 2 },
        },
        shelves = {
            { 5.2, 16.5, true, 0, 1 }, { 50.5, 16.5, false, 0, 1 },
            { 5.2, 24.5, true, FLOOR_H, 2 }, { 31.5, 22.5, true, FLOOR_H, 2 },
        },
        itemSpotsF1 = {
            { x = 5.5,  z = 5.2,  desk = true },
            { x = 22.5, z = 12.2, desk = true },
            { x = 40.5, z = 26.5, desk = true },
            { x = 31.5, z = 5.2,  desk = true },
            { x = 19.5, z = 30.2, desk = true },
            { x = 5.2,  z = 16.5, desk = false },
        },
        itemSpotsF2 = {
            { x = 50.8, z = 5.2,  desk = true },
            { x = 5.2,  z = 24.5, desk = false },
            { x = 14.5, z = 5.2,  desk = true },
            { x = 31.5, z = 22.5, desk = false },
            { x = 49.5, z = 14.2, desk = true },
            { x = 28.5, z = 5.2,  desk = true },
        },
        clutterDesks = {
            { 5.5, 5.2, 0, 1, 1 }, { 22.5, 12.2, 0, 1, 2 }, { 19.5, 30.2, 0, 1, 3 },
            { 14.5, 5.2, FLOOR_H, 2, 4 }, { 49.5, 14.2, FLOOR_H, 2, 5 },
        },
        notes = {
            { kind = "LEDGER BOOK", title = "RING SECURITY LEDGER", half = "A", x = 5.5, y = 0.85, z = 5.2, fl = 1, wall = false,
              msg = "First two safe digits:  [ %s _ _ ]. Check the South Atrium wall behind the monitor." },
            { kind = "WALL WRITING", title = "RING CHALK MESSAGE", half = "B", x = 26.5, y = 1.42, z = 32.88, fl = 1, wall = true,
              msg = "Scratched into concrete:  \"LAST TWO: _ _ %s\"" },
            { kind = "CLIPBOARD", title = "RING OVERRIDE BRIEF", half = "", x = 22.5, y = 0.85, z = 12.2, fl = 1, wall = false,
              msg = "Monitor sits at South Atrium; press #1-#4 around the outer ring in order." },
            { kind = "CHALK NOTE", title = "ARCHIVE WALL NOTE", half = "", x = 49.5, y = FLOOR_H + 0.85, z = 14.2, fl = 2, wall = false,
              msg = "Boarded closet holds Safe Key in SW Archive; iron safe sits in NW Director's Suite." },
        },
        puddles1 = { { 10.5, 22.5 }, { 25.5, 10.5 }, { 43.5, 19.5 } },
        boards1  = { { 19.5, 7.5 }, { 25.5, 25.5 }, { 40.5, 7.5 } },
        puddles2 = { { 43.5, 16.5 }, { 25.5, 25.5 }, { 10.5, 19.5 } },
        boards2  = { { 28.5, 25.5 }, { 28.5, 7.5 }, { 10.5, 16.5 } },
        holes1   = { { 7.5, 22.5 }, { 25.5, 10.5 }, { 43.5, 19.5 } },
        holes2   = { { 43.5, 16.5 }, { 25.5, 25.5 } },
    },
}

function MapsMod.getDef(coop: boolean, presetOpt: number?): any?
    local p = math.clamp(math.floor(presetOpt or 1), 1, 3)
    if p <= 1 then return nil end
    return PRESETS[(if coop then "coop_" else "solo_") .. tostring(p)]
end

function MapsMod.sectorLabel(coop: boolean, presetOpt: number?): string
    local p = math.clamp(math.floor(presetOpt or 1), 1, 3)
    local names: { string } = if coop then MapsMod.NAMES_COOP else MapsMod.NAMES_SOLO
    return string.format("MAP %d/3: %s", p, names[p] or "SECTOR A")
end

function MapsMod.menuLabel(self: any): string
    local p = math.clamp(math.floor(self.mapPreset or 1), 1, 3)
    local tag = string.char(64 + p)
    if self.mapAutoCycle ~= false then
        return string.format("MAP: AUTO (SECTOR %s)", tag)
    end
    return string.format("MAP: FIXED SECTOR %s", tag)
end

function MapsMod.cycleOption(self: any)
    if self.mapAutoCycle ~= false then
        self.mapAutoCycle = false
        self.mapPreset = 1
    elseif (self.mapPreset or 1) < 3 then
        self.mapPreset += 1
    else
        self.mapAutoCycle = true
        self.mapPreset = 1
    end
end

function MapsMod.advanceAutoMap(self: any)
    if self.hasStartedRun and self.mapAutoCycle ~= false then
        self.mapPreset = ((math.floor(self.mapPreset or 1)) % 3) + 1
    end
    self.hasStartedRun = true
end

function MapsMod.applyCfg(cfg: any, presetOpt: number?): any
    local def = MapsMod.getDef(cfg.coop == true, presetOpt)
    if def == nil then return cfg end
    cfg.spawn1 = v3(def.spawn1[1], def.spawn1[2], def.spawn1[3])
    cfg.spawn2 = if def.spawn2 then v3(def.spawn2[1], def.spawn2[2], def.spawn2[3]) else cfg.spawn1
    cfg.wsDoorPos = v3(def.wsDoorPos[1], def.wsDoorPos[2], def.wsDoorPos[3])
    cfg.wsHoriz = def.wsHoriz
    cfg.closetPos = v3(def.closetPos[1], def.closetPos[2], def.closetPos[3])
    cfg.safePos = v3(def.safePos[1], def.safePos[2], def.safePos[3])
    if def.raidBtns ~= nil then
        local rb: { any } = {}
        for i, pt in def.raidBtns do rb[i] = v3(pt[1], pt[2], pt[3]) end
        cfg.raidBtns = rb
    end
    if def.raidMonitor ~= nil then
        cfg.raidMonitor = v3(def.raidMonitor[1], def.raidMonitor[2], def.raidMonitor[3])
    end
    return cfg
end

function MapsMod.applyMonsterSpawns(self: any)
    local def = MapsMod.getDef(self.cfg.coop == true, self.mapPreset)
    if def == nil or self.monsters == nil then return end
    local m1 = self.monsters[1]
    if m1 ~= nil and def.mon1 ~= nil then
        m1.pos = v3(def.mon1[1], def.mon1[2], def.mon1[3])
        m1.target = v3(def.mon1[4], def.mon1[5], def.mon1[6])
    end
    local m2 = self.monsters[2]
    if m2 ~= nil and def.mon2Tgt ~= nil then
        m2.target = v3(def.mon2Tgt[1], def.mon2Tgt[2], def.mon2Tgt[3])
    end
end

function MapsMod.isOpenCell1(coop: boolean, preset: number, c: number, r: number): boolean?
    local def = MapsMod.getDef(coop, preset)
    if def == nil then return nil end
    return COOP.inRectList(c, r, def.f1Rooms) or COOP.inPairList(c, r, def.f1Doors)
end

function MapsMod.isOpenCell2(coop: boolean, preset: number, c: number, r: number): boolean?
    local def = MapsMod.getDef(coop, preset)
    if def == nil then return nil end
    return COOP.inRectList(c, r, def.f2Rooms) or COOP.inPairList(c, r, def.f2Doors)
end

function MapsMod.buildPresetInterior(self: any, coop: boolean, raidMod: any): boolean
    local def = MapsMod.getDef(coop, self.mapPreset)
    if def == nil then return false end
    local MAT = OPS.MAT

    for _, p in def.pillars1 do
        local x, z = COOP.cellCenter(p[1], p[2])
        OPS.addBox(self, x, WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 1)
    end
    for _, p in def.pillars2 do
        local x, z = COOP.cellCenter(p[1], p[2])
        OPS.addBox(self, x, FLOOR_H + WALLH / 2, z, 1, WALLH, 1, MAT.pillar, 0, true, "", 2)
    end

    for i, spec in def.brSpecs do
        local p, yaw = v3(spec[1], spec[2], spec[3]), spec[4]
        self.breakers[i] = { pos = p, on = false, ledIdx = i - 1, faceYaw = yaw, leverAnim = 0 }
        local ca, sa = math.cos(yaw), math.sin(yaw)
        local lx = p.x + ca * 0.125 + sa * 0.152
        local lz = p.z - sa * 0.125 + ca * 0.152
        OPS.addBox(self, lx, p.y + 0.17, lz, 0.055, 0.055, 0.055, MAT.led + ((i - 1) % 4), 0, false, "brLed" .. tostring(i), 1)
    end

    if coop then
        raidMod.addRaidHardware(self)
    end

    local dp = self.cfg.doorPos
    OPS.addBox(self, dp.x, 1.3, dp.z, 0.15, 2.6, 3.0, MAT.door, 0, true, "door", 1)
    OPS.addBox(self, dp.x, 2.85, dp.z, 0.4, 0.4, 3.0, MAT.sign, 0, false, "sign", 1)
    OPS.addBox(self, dp.x, 1.3, dp.z - 1.5, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)
    OPS.addBox(self, dp.x, 1.3, dp.z + 1.5, 0.4, 2.6, 0.35, MAT.frame, 0, false, "", 1)

    COOP.addFloor2LockKit(self, coop)

    for _, d in def.intDoors do OPS.addIntDoor(self, d[1], d[2], d[3]) end
    for _, pl in def.pipeLeaks do COOP.addPipeLeak(self, pl[1], pl[2], pl[3], pl[4], pl[5], pl[6], pl[7]) end
    for _, l in def.lockers do OPS.addLocker(self, l[1], l[2], l[3], l[4], l[5]) end
    for _, b in def.benches do OPS.addBench(self, b[1], b[2], b[3], b[4], b[5], b[6]) end
    for _, d in def.desks do OPS.addDesk(self, d[1], d[2], d[3], d[4], d[5]) end
    for _, s in def.shelves do OPS.addShelf(self, s[1], s[2], s[3], s[4], s[5]) end

    local cp, sf = self.cfg.closetPos, self.cfg.safePos
    local d1, d2, d3 = def.itemSpotsF1[1], def.itemSpotsF1[2], def.itemSpotsF1[3]
    local d4, d7, d8 = def.itemSpotsF2[1], def.itemSpotsF2[2], def.itemSpotsF2[3]
    OPS.addItem(self, 1, "SCREWDRIVER",  v3(d1.x, 0.86, d1.z),                    0.07, 0.07, 0.34, 1)
    OPS.addItem(self, 2, "BOLT CUTTERS", v3(d2.x, 0.86, d2.z),                    0.34, 0.08, 0.14, 1)
    OPS.addItem(self, 3, "POWER FUSE",   v3(d3.x, 0.89, d3.z),                    0.11, 0.15, 0.11, 1)
    OPS.addItem(self, 4, "CROWBAR",      v3(d4.x, FLOOR_H + 0.86, d4.z),          0.46, 0.07, 0.10, 2)
    OPS.addItem(self, 5, "SAFE KEY",     v3(cp.x - 0.52, FLOOR_H + 0.98, cp.z + 0.22), 0.20, 0.06, 0.10, 2)
    OPS.addItem(self, 6, "MASTER KEY",   v3(sf.x, FLOOR_H + 0.52, sf.z - 0.37),   0.24, 0.06, 0.12, 2)
    OPS.addItem(self, 7, "UTILITY KEY",  v3(d7.x, FLOOR_H + 1.19, d7.z),          0.22, 0.06, 0.11, 2)
    OPS.addItem(self, 8, "PIPE WRENCH",  v3(d8.x, FLOOR_H + 0.86, d8.z),          0.42, 0.07, 0.12, 2)

    raidMod.randomizeItems(self)
    raidMod.buildLivedInBoxes(self)
    OPS.L3.build(self)

    for _, p in def.puddles1 do
        OPS.addBox(self, p[1], 0.09, p[2], 1.5, 0.02, 1.5, MAT.floor, 1, false, "", 1)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], 0, p[2]), kind = 0, armed = true, floor = 1 }
    end
    for _, p in def.boards1 do
        OPS.addBox(self, p[1], 0.095, p[2], 1.15, 0.035, 0.42, MAT.door, 0, false, "", 1)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], 0, p[2]), kind = 1, armed = true, floor = 1 }
    end
    for _, p in def.puddles2 do
        OPS.addBox(self, p[1], FLOOR_H + 0.05, p[2], 1.5, 0.02, 1.5, MAT.floor, 1, false, "", 2)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], FLOOR_H, p[2]), kind = 0, armed = true, floor = 2 }
    end
    for _, p in def.boards2 do
        OPS.addBox(self, p[1], FLOOR_H + 0.055, p[2], 1.15, 0.035, 0.42, MAT.door, 0, false, "", 2)
        self.hazards[#self.hazards + 1] = { pos = v3(p[1], FLOOR_H, p[2]), kind = 1, armed = true, floor = 2 }
    end
    for _, p in def.holes1 do
        OPS.addBox(self, p[1], WALLH - 0.02, p[2], 1.2, 0.05, 1.2, MAT.ceiling, 1, false, "", 1)
    end
    for _, p in def.holes2 do
        OPS.addBox(self, p[1], FLOOR_H + WALLH - 0.02, p[2], 1.2, 0.05, 1.2, MAT.ceiling, 1, false, "", 2)
    end
    return true
end

return MapsMod

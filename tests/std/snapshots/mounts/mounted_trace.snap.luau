-- The "(1)" in this snapshot's trace is the id of the .mounts.json that
-- declared "Lib". Lute numbers mounts files in the order it reads them, so the
-- id is 1 only because this is the first and only mounts file this run reads.
-- If a change makes Lute read another mounts file first, this snapshot will
-- break even though nothing is wrong. The runner could replace the id with a
-- placeholder, but that isn't needed while the id stays 1.

local trace = require("@Lib")

trace()

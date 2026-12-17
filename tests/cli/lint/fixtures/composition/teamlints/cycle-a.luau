-- Extends cycle-b from an override, and cycle-b extends this preset back
return { name = "a", overrides = { { paths = { "**" }, extends = { "./cycle-b" } } } }

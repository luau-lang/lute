#pragma once

#include "lute/memoryvfs.h"

class StdLibVfs : public MemoryVfs
{
public:
    StdLibVfs();
};

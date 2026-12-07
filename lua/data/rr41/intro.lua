return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080EC821] = true,
        [0x080EC5B9] = true,
        [0x080EC871] = true,
        [0x080EC9D5] = true,
        [0x080EC865] = true,
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078915] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x08078B9D] = true,
      },
      task = 0x08078C25,
      data = { 0, 3 },
    },
    {
      stage = 4,
      cb2 = {
        [0x08078B9D] = true,
      },
      task = 0x08078C25,
      data = { 0, 5 },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078B9D] = true,
      },
    },
    {
      stage = 4,
      cb2 = {
        [0x0800C301] = true,
        [0x0800C2D5] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x0812EB11] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809D9E1] = true,
        [0x0809FB71] = true,
        [0x08130C65] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x08078915] = true,
  },
  menu = {
    cb2 = 0x0800C2D5,
    input = 0x0800CA55,
    pressed = 0x0800CA95,
    auto = true,
  },
  speech = {
    cb2 = 0x0812EB11,
    first = 0x0812EB59,
    last = 0x08130C21,
  },
  gender = {
    ask = 0x0812FDC1,
    choose = 0x0812FFA5,
    tell = {
      [0x0812FE89] = true,
      [0x0812FFA5] = true,
    },
    menu = {
      [0x0812FFA5] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F0B1,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F4A9,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x08130555,
      yes = 0x08130651,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x08130555,
      yes = 0x08130695,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

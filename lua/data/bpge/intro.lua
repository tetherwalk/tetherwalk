return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080EC7F9] = true,
        [0x080EC591] = true,
        [0x080EC849] = true,
        [0x080EC9AD] = true,
        [0x080EC83D] = true,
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
        [0x0812EAE9] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809D9B5] = true,
        [0x0809FB45] = true,
        [0x08130C3D] = true,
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
    cb2 = 0x0812EAE9,
    first = 0x0812EB31,
    last = 0x08130BF9,
  },
  gender = {
    ask = 0x0812FD99,
    choose = 0x0812FF7D,
    tell = {
      [0x0812FE61] = true,
      [0x0812FF7D] = true,
    },
    menu = {
      [0x0812FF7D] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F089,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F481,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x0813052D,
      yes = 0x08130629,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x0813052D,
      yes = 0x0813066D,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

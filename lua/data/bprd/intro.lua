return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080ECA45] = true,
        [0x080EC7DD] = true,
        [0x080ECA95] = true,
        [0x080ECBF9] = true,
        [0x080ECA89] = true,
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078879] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x08078B01] = true,
      },
      task = 0x08078B89,
      data = { 0, 3 },
    },
    {
      stage = 4,
      cb2 = {
        [0x08078B01] = true,
      },
      task = 0x08078B89,
      data = { 0, 5 },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078B01] = true,
      },
    },
    {
      stage = 4,
      cb2 = {
        [0x0800C281] = true,
        [0x0800C255] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x0812EB61] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DAC5] = true,
        [0x0809FC65] = true,
        [0x08130CB5] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x08078879] = true,
  },
  menu = {
    cb2 = 0x0800C255,
    input = 0x0800C9D9,
    pressed = 0x0800CA19,
    auto = true,
  },
  speech = {
    cb2 = 0x0812EB61,
    first = 0x0812EBA9,
    last = 0x08130C71,
  },
  gender = {
    ask = 0x0812FE11,
    choose = 0x0812FFF5,
    tell = {
      [0x0812FED9] = true,
      [0x0812FFF5] = true,
    },
    menu = {
      [0x0812FFF5] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F101,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F4F9,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x081305A5,
      yes = 0x081306A1,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x081305A5,
      yes = 0x081306E5,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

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
        [0x08078865] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x08078AED] = true,
      },
      task = 0x08078B75,
      data = { 0, 3 },
    },
    {
      stage = 4,
      cb2 = {
        [0x08078AED] = true,
      },
      task = 0x08078B75,
      data = { 0, 5 },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078AED] = true,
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
        [0x0812EBA1] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DAB1] = true,
        [0x0809FC45] = true,
        [0x08130CF5] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x08078865] = true,
  },
  menu = {
    cb2 = 0x0800C255,
    input = 0x0800C9D9,
    pressed = 0x0800CA19,
    auto = true,
  },
  speech = {
    cb2 = 0x0812EBA1,
    first = 0x0812EBE9,
    last = 0x08130CB1,
  },
  gender = {
    ask = 0x0812FE51,
    choose = 0x08130035,
    tell = {
      [0x0812FF19] = true,
      [0x08130035] = true,
    },
    menu = {
      [0x08130035] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F141,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F539,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x081305E5,
      yes = 0x081306E1,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x081305E5,
      yes = 0x08130725,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

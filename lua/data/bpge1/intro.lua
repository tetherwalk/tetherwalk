return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080EC80D] = true,
        [0x080EC5A5] = true,
        [0x080EC85D] = true,
        [0x080EC9C1] = true,
        [0x080EC851] = true,
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078929] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x08078BB1] = true,
      },
      task = 0x08078C39,
      data = { 0, 3 },
    },
    {
      stage = 4,
      cb2 = {
        [0x08078BB1] = true,
      },
      task = 0x08078C39,
      data = { 0, 5 },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078BB1] = true,
      },
    },
    {
      stage = 4,
      cb2 = {
        [0x0800C315] = true,
        [0x0800C2E9] = true,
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
        [0x0809D9C9] = true,
        [0x0809FB59] = true,
        [0x08130CB5] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x08078929] = true,
  },
  menu = {
    cb2 = 0x0800C2E9,
    input = 0x0800CA69,
    pressed = 0x0800CAA9,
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

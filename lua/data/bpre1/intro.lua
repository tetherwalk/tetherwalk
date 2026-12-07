return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080EC835] = true,
        [0x080EC5CD] = true,
        [0x080EC885] = true,
        [0x080EC9E9] = true,
        [0x080EC879] = true,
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
        [0x0812EB89] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809D9F5] = true,
        [0x0809FB85] = true,
        [0x08130CDD] = true,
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
    cb2 = 0x0812EB89,
    first = 0x0812EBD1,
    last = 0x08130C99,
  },
  gender = {
    ask = 0x0812FE39,
    choose = 0x0813001D,
    tell = {
      [0x0812FF01] = true,
      [0x0813001D] = true,
    },
    menu = {
      [0x0813001D] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F129,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F521,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x081305CD,
      yes = 0x081306C9,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x081305CD,
      yes = 0x0813070D,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

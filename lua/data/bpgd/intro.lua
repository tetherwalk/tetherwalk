return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080ECA1D] = true,
        [0x080EC7B5] = true,
        [0x080ECA6D] = true,
        [0x080ECBD1] = true,
        [0x080ECA61] = true,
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
        [0x0812EB39] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DA99] = true,
        [0x0809FC39] = true,
        [0x08130C8D] = true,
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
    cb2 = 0x0812EB39,
    first = 0x0812EB81,
    last = 0x08130C49,
  },
  gender = {
    ask = 0x0812FDE9,
    choose = 0x0812FFCD,
    tell = {
      [0x0812FEB1] = true,
      [0x0812FFCD] = true,
    },
    menu = {
      [0x0812FFCD] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F0D9,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F4D1,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x0813057D,
      yes = 0x08130679,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x0813057D,
      yes = 0x081306BD,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

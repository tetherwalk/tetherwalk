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
        [0x0812EB79] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DA85] = true,
        [0x0809FC19] = true,
        [0x08130CCD] = true,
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
    cb2 = 0x0812EB79,
    first = 0x0812EBC1,
    last = 0x08130C89,
  },
  gender = {
    ask = 0x0812FE29,
    choose = 0x0813000D,
    tell = {
      [0x0812FEF1] = true,
      [0x0813000D] = true,
    },
    menu = {
      [0x0813000D] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F119,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F511,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x081305BD,
      yes = 0x081306B9,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x081305BD,
      yes = 0x081306FD,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

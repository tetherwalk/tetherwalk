return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080ECB05] = true,
        [0x080EC89D] = true,
        [0x080ECB55] = true,
        [0x080ECCB9] = true,
        [0x080ECB49] = true,
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078939] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x08078BC1] = true,
      },
      task = 0x08078C49,
      data = { 0, 3 },
    },
    {
      stage = 4,
      cb2 = {
        [0x08078BC1] = true,
      },
      task = 0x08078C49,
      data = { 0, 5 },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078BC1] = true,
      },
    },
    {
      stage = 4,
      cb2 = {
        [0x0800C26D] = true,
        [0x0800C241] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x0812EC1D] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DB85] = true,
        [0x0809FD25] = true,
        [0x08130D71] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x08078939] = true,
  },
  menu = {
    cb2 = 0x0800C241,
    input = 0x0800C9C5,
    pressed = 0x0800CA05,
    auto = true,
  },
  speech = {
    cb2 = 0x0812EC1D,
    first = 0x0812EC65,
    last = 0x08130D2D,
  },
  gender = {
    ask = 0x0812FECD,
    choose = 0x081300B1,
    tell = {
      [0x0812FF95] = true,
      [0x081300B1] = true,
    },
    menu = {
      [0x081300B1] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F1BD,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F5B5,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x08130661,
      yes = 0x0813075D,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x08130661,
      yes = 0x081307A1,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

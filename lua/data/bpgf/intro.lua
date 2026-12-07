return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080ECADD] = true,
        [0x080EC875] = true,
        [0x080ECB2D] = true,
        [0x080ECC91] = true,
        [0x080ECB21] = true,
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
        [0x0812EBF5] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DB59] = true,
        [0x0809FCF9] = true,
        [0x08130D49] = true,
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
    cb2 = 0x0812EBF5,
    first = 0x0812EC3D,
    last = 0x08130D05,
  },
  gender = {
    ask = 0x0812FEA5,
    choose = 0x08130089,
    tell = {
      [0x0812FF6D] = true,
      [0x08130089] = true,
    },
    menu = {
      [0x08130089] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F195,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F58D,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x08130639,
      yes = 0x08130735,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x08130639,
      yes = 0x08130779,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x080ECB2D] = true,
        [0x080EC8C5] = true,
        [0x080ECB7D] = true,
        [0x080ECCE1] = true,
        [0x080ECB71] = true,
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x0807894D] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x08078BD5] = true,
      },
      task = 0x08078C5D,
      data = { 0, 3 },
    },
    {
      stage = 4,
      cb2 = {
        [0x08078BD5] = true,
      },
      task = 0x08078C5D,
      data = { 0, 5 },
    },
    {
      stage = 2,
      cb2 = {
        [0x08078BD5] = true,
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
        [0x0812EC8D] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DB99] = true,
        [0x0809FD2D] = true,
        [0x08130DE1] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x0807894D] = true,
  },
  menu = {
    cb2 = 0x0800C241,
    input = 0x0800C9C5,
    pressed = 0x0800CA05,
    auto = true,
  },
  speech = {
    cb2 = 0x0812EC8D,
    first = 0x0812ECD5,
    last = 0x08130D9D,
  },
  gender = {
    ask = 0x0812FF3D,
    choose = 0x08130121,
    tell = {
      [0x08130005] = true,
      [0x08130121] = true,
    },
    menu = {
      [0x08130121] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F22D,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F625,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x081306D1,
      yes = 0x081307CD,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x081306D1,
      yes = 0x08130811,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

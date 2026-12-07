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
        [0x0812EC65] = true,
      },
      speech = true,
    },
    {
      stage = 5,
      cb2 = {
        [0x0809DB6D] = true,
        [0x0809FD01] = true,
        [0x08130DB9] = true,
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
    cb2 = 0x0812EC65,
    first = 0x0812ECAD,
    last = 0x08130D75,
  },
  gender = {
    ask = 0x0812FF15,
    choose = 0x081300F9,
    tell = {
      [0x0812FFDD] = true,
      [0x081300F9] = true,
    },
    menu = {
      [0x081300F9] = true,
    },
    text = "intro.gender_narrow",
  },
  press = {
    {
      task = 0x0812F205,
      fade = true,
      nob = true,
      pages = true,
    },
    {
      task = 0x0812F5FD,
      state = 1080,
      value = 1,
      nob = true,
      pages = true,
    },
  },
  names = {
    {
      yesno = 0x081306A9,
      yes = 0x081307A5,
      text = "intro.wait_name",
      restart = true,
    },
    {
      yesno = 0x081306A9,
      yes = 0x081307E9,
      text = "intro.wait_rival",
      restart = true,
    },
  },
}

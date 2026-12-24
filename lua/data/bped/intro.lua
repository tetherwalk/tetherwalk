return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x0816CB15] = true,
        [0x0816C869] = true, -- MainCB2_Intro
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x0816C8BD] = true,
        [0x080AA7C1] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x080AAB49] = true, -- MainCB2#1
      },
      task = 0x080AAD81,
    },
    {
      stage = 2,
      cb2 = {
        [0x080AAB49] = true, -- MainCB2#1
      },
    },
    {
      stage = 4,
      cb2 = {
        [0x080AAED5] = true,
        [0x0802F6E1] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x0802F6B5] = true,
      },
      speech = true,
    },
    {
      stage = 4,
      cb2 = {
        [0x0802F6B5] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x080E2A5D] = true,
        [0x080E4BC1] = true,
        [0x0803167D] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x080AA7C1] = true,
    [0x0816C8BD] = true,
  },
  menu = {
    cb2 = 0x0802F6B5,
    input = 0x08030251,
    pressed = 0x08030281,
  },
  speech = {
    cb2 = 0x0802F6B5,
    first = 0x080307B5,
    last = 0x08032621,
  },
  gender = {
    ask = 0x08030DCD,
    choose = 0x08030E3D,
    tell = {
      [0x08030E0D] = true,
      [0x08030E3D] = true,
    },
    menu = {
      [0x08030E3D] = true,
      [0x08030ED9] = true,
      [0x08030F81] = true,
    },
    reshow = 0x08030E0D,
  },
  press = {
    {
      task = 0x08031045,
    },
  },
  names = {
    {
      yesno = 0x0803118D,
      yes = 0x08031225,
      text = "intro.wait_name",
    },
  },
}

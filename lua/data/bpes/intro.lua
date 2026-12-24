return {
  stages = {
    {
      stage = 1,
      cb2 = {
        [0x0816CC15] = true,
        [0x0816C969] = true, -- MainCB2_Intro
      },
    },
    {
      stage = 2,
      cb2 = {
        [0x0816C9BD] = true,
        [0x080AA7B9] = true,
      },
    },
    {
      stage = 3,
      cb2 = {
        [0x080AAB41] = true, -- MainCB2#1
      },
      task = 0x080AAD79,
    },
    {
      stage = 2,
      cb2 = {
        [0x080AAB41] = true, -- MainCB2#1
      },
    },
    {
      stage = 4,
      cb2 = {
        [0x080AAECD] = true,
        [0x0802F6DD] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x0802F6B1] = true,
      },
      speech = true,
    },
    {
      stage = 4,
      cb2 = {
        [0x0802F6B1] = true,
      },
    },
    {
      stage = 5,
      cb2 = {
        [0x080E2A5D] = true,
        [0x080E4BB5] = true,
        [0x08031679] = true,
      },
      after = 5,
    },
  },
  nostart = {
    [0x080AA7B9] = true,
    [0x0816C9BD] = true,
  },
  menu = {
    cb2 = 0x0802F6B1,
    input = 0x0803024D,
    pressed = 0x0803027D,
  },
  speech = {
    cb2 = 0x0802F6B1,
    first = 0x080307B1,
    last = 0x0803261D,
  },
  gender = {
    ask = 0x08030DC9,
    choose = 0x08030E39,
    tell = {
      [0x08030E09] = true,
      [0x08030E39] = true,
    },
    menu = {
      [0x08030E39] = true,
      [0x08030ED5] = true,
      [0x08030F7D] = true,
    },
    reshow = 0x08030E09,
  },
  press = {
    {
      task = 0x08031041,
    },
  },
  names = {
    {
      yesno = 0x08031189,
      yes = 0x08031221,
      text = "intro.wait_name",
    },
  },
}

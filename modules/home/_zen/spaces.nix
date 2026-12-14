{ containers, ... }:{
  "Personal" = {
    icon = "chrome://browser/skin/zen-icons/selectable/people.svg";
    position = 1000;
    # container = containers."Personal".id;
    theme = {
      type = "gradient";
      colors = [{
        algorithm = "floating";
        type = "explicit-lightness";
        red = 107;
        green = 126;
        blue = 148;
        lightness = 50;
        position = { x = 51; y = 97; };
      }];
      opacity = 0.5;
    };
  };

  "NJIT" = {
    icon = "chrome://browser/skin/zen-icons/selectable/school.svg";
    position = 2000;
    # container = containers."School".id;
    theme = {
      type = "gradient";
      colors = [{
        algorithm = "floating";
        type = "explicit-lightness";
        red = 190;
        green = 20;
        blue = 30;
        lightness = 50;
        position = { x = 50; y = 100; };
      }];
      opacity = 0.5;
    };
  };

  "Research" = {
    icon = "chrome://browser/skin/zen-icons/selectable/code.svg";
    position = 3000;
    # container = containers."School".id;
    theme = {
      type = "gradient";
      colors = [{
        algorithm = "floating";
        type = "explicit-lightness";
        red = 30;
        green = 150;
        blue = 130;
        lightness = 50;
        position = { x = 50; y = 100; };
      }];
      opacity = 0.5;
    };
  };
}

{...}: {
  flake.modules.homeManager.git = {...}: {
    programs.git = {
      enable = true;
      lfs.enable = true;
      settings = {
        user.name = "Garrett Gonzalez-Rivas";
        user.email = "grg@njit.edu";

        init.defaultBranch = "main";
        pull.rebase = true;
        rebase.autoStash = true;
        rebase.updateRefs = true; # stacked branches follow a rebase
        rerere.enabled = true; # replay recorded conflict resolutions
        fetch.prune = true;

        push.autoSetupRemote = true;
        push.useForceIfIncludes = true;

        diff.algorithm = "histogram";
        diff.colorMoved = "default";
        merge.conflictStyle = "zdiff3";
        commit.verbose = true;

        branch.sort = "-committerdate";
        tag.sort = "version:refname";
        help.autocorrect = "prompt";

        alias.pf = "push --force-with-lease";
      };
    };

    programs.delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        navigate = true; # n/N jump between files
        line-numbers = true;
      };
    };
  };
}

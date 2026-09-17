"""Packaged host actions are dispatched before opening the follower runtime."""
import sys


def main(argv=None):
    args = list(sys.argv[1:] if argv is None else argv)
    for flag, action in (("--calibration-job", "run_job"), ("--self-check-json", "self_check")):
        if flag in args:
            if len(args) != 2 or args[0] != flag:
                print(f"{flag} requires exactly one absolute JSON path", file=sys.stderr)
                return 2
            from tools.follower_ml import calibration_job
            try:
                return getattr(calibration_job, action)(args[1])
            except (ValueError, OSError) as error:
                print(f"{type(error).__name__}: {error}", file=sys.stderr)
                return 2
    if "--use-bundled-bank" in args:
        if args.count("--use-bundled-bank") != 1 or "--template-bank" in args:
            print("Use one bundled bank flag or one explicit template bank", file=sys.stderr)
            return 2
        from tools.follower_ml.calibration_job import bundled_bank_path
        args.remove("--use-bundled-bank")
        args.extend(("--template-bank", str(bundled_bank_path())))
    from tools.follower_ml.runtime import main as runtime_main
    previous = sys.argv
    try:
        sys.argv = [previous[0], *args]
        return runtime_main()
    finally:
        sys.argv = previous


if __name__ == "__main__":
    raise SystemExit(main())

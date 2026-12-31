// Serializes multi-store schedule mutations such as backup restore,
// reminder edits and shift removal. Each caller must release in a finally block.
export class ScheduleMutationCoordinator {
  private static tail: Promise<void> = Promise.resolve();

  static async acquire(): Promise<() => void> {
    const previous = ScheduleMutationCoordinator.tail;
    let releaseCurrent: () => void = () => {};
    ScheduleMutationCoordinator.tail = new Promise<void>((resolve: () => void) => {
      releaseCurrent = resolve;
    });
    await previous;
    let released = false;
    return (): void => {
      if (released) return;
      released = true;
      releaseCurrent();
    };
  }
}

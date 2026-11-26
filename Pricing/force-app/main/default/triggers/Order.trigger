trigger Order on Order (before update, after insert, after update) {
    new OrderHandler().run();
}
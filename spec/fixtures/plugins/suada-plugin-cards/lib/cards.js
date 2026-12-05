export default function(api) {
  api.registerTransition("flip", ({to, play, duration}) => {
    to.dataset.transitionPlayed = "flip";
    play(to, [{transform:"rotate(3deg)"}, {transform:"none"}], duration);
  });
  api.on("mount", ({root}) => { root.host.dataset.cards = "loaded"; });
}

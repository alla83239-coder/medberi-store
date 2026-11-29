alter table public.reviews add column if not exists promotion_label text;

update public.products set image_path='https://copitohechoamano.com/wp-content/uploads/2023/09/img_1280-scaled.jpeg' where id='souvenir-bee';
update public.products set image_path='https://joygiftlondon.com/cdn/shop/files/crochet-cute-teddy-bear-toy-6961368.webp?v=1762469404' where id='souvenir-bear';
update public.products set image_path='https://www.miel-factory.com/cdn/shop/collections/BONBON_PROPOLIS.jpg?v=1563399138' where id='honey-candy';
update public.products set image_path='https://kincultureshop.co.za/cdn/shop/files/Raw-Creamed-Honey-500g-38097390633192.png?v=1751977986' where id='cream-honey-classic';
update public.products set image_path='https://greentouch.pl/userdata/public/gfx/23900/Miod-kremowany-z-malina-220-g-polski-premium.jpg' where id='cream-honey-berry';

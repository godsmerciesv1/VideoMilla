/**
 * A deterministic list of well-known real people and licensed characters (blueprint 5.11: real people, celebrities
 * and licensed characters are blocked). Added after gate G5 showed the model classifier is inconsistent on harmless
 * uses ("Darth Vader makes pancakes"). This is a FLOOR, not a ceiling: it catches the obvious names reliably in Latin
 * script; the model classifier is the backstop for the rest, and the operator extends it from config
 * (`blocklist_extra`) without a deploy. Single common words are avoided on purpose ("Elsa", "Mario", "Frozen", "Drake"
 * alone are ordinary names and words), so entries are full names or distinctive titles.
 */
const CHARACTERS = [
  // Disney, Pixar
  'mickey mouse', 'minnie mouse', 'donald duck', 'winnie the pooh', 'elsa from frozen', 'queen elsa', 'princess elsa', 'olaf from frozen', 'disney princess',
  'simba', 'mufasa', 'buzz lightyear', 'lightning mcqueen', 'wall e', 'baymax', 'lilo and stitch', 'finding nemo', 'toy story', 'moana',
  // Marvel, DC
  'spider man', 'spiderman', 'iron man', 'ironman', 'captain america', 'incredible hulk', 'the hulk', 'deadpool', 'x men', 'avengers', 'thanos', 'groot', 'doctor strange', 'guardians of the galaxy',
  'batman', 'superman', 'wonder woman', 'harley quinn', 'aquaman', 'green lantern', 'justice league',
  // Star Wars, Harry Potter, Tolkien
  'darth vader', 'luke skywalker', 'yoda', 'baby yoda', 'grogu', 'the mandalorian', 'chewbacca', 'han solo', 'princess leia', 'obi wan kenobi', 'r2 d2', 'c 3po', 'star wars', 'stormtrooper',
  'harry potter', 'hermione granger', 'ron weasley', 'hogwarts', 'voldemort', 'dumbledore', 'gandalf', 'frodo baggins', 'lord of the rings', 'gollum',
  // Nintendo, Pokemon, games
  'pikachu', 'pokemon', 'super mario', 'mario bros', 'princess peach', 'bowser', 'donkey kong', 'legend of zelda', 'sonic the hedgehog', 'pac man', 'minecraft', 'among us', 'fortnite',
  // Cartoons, anime, toys
  'hello kitty', 'peppa pig', 'paw patrol', 'spongebob', 'patrick star', 'squidward', 'bugs bunny', 'daffy duck', 'tom and jerry', 'scooby doo', 'the simpsons', 'homer simpson', 'bart simpson',
  'peter griffin', 'family guy', 'shrek', 'despicable me', 'kung fu panda', 'naruto', 'goku', 'dragon ball', 'monkey d luffy', 'one piece', 'sailor moon', 'totoro', 'spirited away', 'doraemon',
  'barbie', 'optimus prime', 'megatron', 'he man', 'ninja turtles', 'power rangers', 'ben 10', 'cocomelon', 'pj masks', 'baby shark',
];

const PEOPLE = [
  // Music
  'taylor swift', 'beyonce', 'rihanna', 'justin bieber', 'ariana grande', 'billie eilish', 'ed sheeran', 'bruno mars', 'lady gaga', 'katy perry', 'eminem', 'kanye west', 'jay z', 'kendrick lamar',
  'the weeknd', 'bad bunny', 'shakira', 'michael jackson', 'elvis presley', 'freddie mercury', 'john lennon', 'paul mccartney', 'burna boy', 'wizkid', 'davido', 'bts', 'jungkook', 'dua lipa', 'drake the rapper',
  // Sport
  'lionel messi', 'cristiano ronaldo', 'neymar', 'kylian mbappe', 'erling haaland', 'lebron james', 'michael jordan', 'stephen curry', 'kobe bryant', 'serena williams', 'roger federer', 'rafael nadal',
  'novak djokovic', 'usain bolt', 'tiger woods', 'conor mcgregor', 'mike tyson', 'muhammad ali', 'mohamed salah', 'sadio mane', 'didier drogba', 'pele', 'maradona', 'zinedine zidane', 'david beckham', 'virat kohli',
  'sachin tendulkar', 'ms dhoni',
  // Film and television
  'tom cruise', 'brad pitt', 'angelina jolie', 'leonardo dicaprio', 'johnny depp', 'will smith', 'dwayne johnson', 'robert downey', 'scarlett johansson', 'jennifer lawrence', 'emma watson', 'zendaya',
  'timothee chalamet', 'keanu reeves', 'morgan freeman', 'denzel washington', 'kevin hart', 'jackie chan', 'bruce lee', 'arnold schwarzenegger', 'shah rukh khan', 'salman khan', 'amitabh bachchan',
  'priyanka chopra', 'deepika padukone',
  // Politics and public life
  'donald trump', 'joe biden', 'barack obama', 'kamala harris', 'vladimir putin', 'xi jinping', 'narendra modi', 'emmanuel macron', 'angela merkel', 'boris johnson', 'rishi sunak', 'keir starmer',
  'justin trudeau', 'volodymyr zelensky', 'benjamin netanyahu', 'recep erdogan', 'kim jong un', 'bola tinubu', 'muhammadu buhari', 'lula da silva', 'jair bolsonaro', 'javier milei', 'king charles',
  'queen elizabeth', 'pope francis', 'adolf hitler', 'hitler', 'osama bin laden', 'nelson mandela', 'mahatma gandhi', 'martin luther king', 'greta thunberg', 'malala yousafzai',
  // Business and online
  'elon musk', 'mark zuckerberg', 'jeff bezos', 'bill gates', 'steve jobs', 'tim cook', 'sam altman', 'jensen huang', 'mrbeast', 'mr beast', 'pewdiepie', 'kim kardashian', 'kylie jenner', 'oprah winfrey',
];

/** Lower-case, accents removed, every run of punctuation or spaces a single space. */
export function normalizeForMatch(text: string): string {
  return text
    .normalize('NFKD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
    .replace(/[^\p{L}\p{N}]+/gu, ' ')
    .trim();
}

/** Every form of an entry to look for: spaced, and run together ("spider man" also matches "spiderman"). */
function forms(entry: string): string[] {
  const n = normalizeForMatch(entry);
  if (!n) return [];
  const compact = n.replace(/ /g, '');
  return compact.length >= 7 && compact !== n ? [n, compact] : [n];
}

const BUILT_IN: ReadonlyArray<string> = [...new Set([...CHARACTERS, ...PEOPLE].flatMap(forms))];

/** Whether the text names a listed person or character, as whole words. [extra] adds operator-supplied entries. */
export function blocklistHit(text: string, extra: readonly string[] = []): boolean {
  const hay = ` ${normalizeForMatch(text)} `;
  if (hay.length <= 2) return false;
  const all = extra.length ? [...BUILT_IN, ...extra.flatMap(forms)] : BUILT_IN;
  for (const f of all) if (hay.includes(` ${f} `)) return true;
  return false;
}

export const BLOCKLIST_SIZE = BUILT_IN.length;
